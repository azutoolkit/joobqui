// Go conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"strconv"
	"sync"
	"time"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

// App is the application's container: what every handler must receive.
type App struct {
	Marker string
	mu     sync.Mutex
	calls  map[string]int
	traces map[string][]string // worker_middleware: task id -> what ran, in order
}

// Trace appends mark to the task's trace and returns a copy of it.
func (a *App) Trace(taskID, mark string) []string {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.traces[taskID] = append(a.traces[taskID], mark)
	return append([]string(nil), a.traces[taskID]...)
}

// Traces returns a copy of the task's trace.
func (a *App) Traces(taskID string) []string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return append([]string{}, a.traces[taskID]...)
}

func (a *App) Count(key string) int {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.calls[key]++
	return a.calls[key]
}

type EC = joobq.ExecutionContext[*App]

var (
	lang    = os.Getenv("CONF_LANG")
	queue   = os.Getenv("CONF_QUEUE")
	wfQueue = os.Getenv("CONF_WF_QUEUE")
	results = os.Getenv("CONF_RESULTS_QUEUE")
)

func nowMs() int64 { return time.Now().UnixMilli() }

// #region wf-non-retryable-error

// CardDeclined is the failure the nonretry workflow lists as non-retryable: the SDK reports an error's type name
// (without the package) as its error_class, so this one is "CardDeclined".
type CardDeclined struct{}

func (*CardDeclined) Error() string { return "card declined" }

// #endregion wf-non-retryable-error

func report(ec *EC, scenario string, p map[string]any, values map[string]any) (any, error) {
	body := map[string]any{"scenario": scenario, "probe": p["probe"], "now_ms": nowMs()}
	for k, v := range values {
		body[k] = v
	}
	_, err := ec.EnqueueJob(joobq.EnqueueJobInput{Queue: results, JobType: "conf.result", Payload: body})
	return nil, err
}

func num(v any) float64 { f, _ := v.(float64); return f }

func mwTask(ec *EC) bool { return ec.Task.Name == "conf.mw" || ec.Task.Name == "conf.mw_skip" }

func taskPayload(ec *EC) map[string]any {
	p := map[string]any{}
	_ = json.Unmarshal(ec.Task.Payload, &p)
	return p
}

// #region middleware
// m1 is the outer middleware: it runs first and reports what ran inside it and the output it got back.
func m1(ec *EC, next func() (any, error)) (any, error) {
	if !mwTask(ec) {
		return next()
	}
	ec.App.Trace(ec.Task.ID, "m1")
	out, err := next()
	if err != nil {
		return out, err
	}
	if _, rerr := report(ec, "mw", taskPayload(ec), map[string]any{"trace": ec.App.Traces(ec.Task.ID), "output": out}); rerr != nil {
		return nil, rerr
	}
	return out, nil
}

// m2 is the inner middleware: it wraps conf.mw's output and short-circuits conf.mw_skip without calling next.
func m2(ec *EC, next func() (any, error)) (any, error) {
	if !mwTask(ec) {
		return next()
	}
	ec.App.Trace(ec.Task.ID, "m2")
	if ec.Task.Name == "conf.mw_skip" {
		return map[string]any{"skipped": true}, nil
	}
	out, err := next()
	if err != nil {
		return out, err
	}
	return map[string]any{"wrapped": out}, nil
}

// #endregion middleware

func main() {
	opts := joobq.JobOptions{Queue: queue}
	// #region job-sealed
	sealed := joobq.DefineJob[*App]("conf.sealed", joobq.JobOptions{Queue: queue, EncryptedFields: []string{"card_number"}},
		func(p map[string]any, ec *EC) (any, error) {
			sum := sha256.Sum256([]byte(p["card_number"].(string)))
			return report(ec, "sealed", p, map[string]any{"card_sha256": hex.EncodeToString(sum[:]), "enqueued_before_ms": p["enqueued_before_ms"]})
		})
	// #endregion job-sealed
	runat := joobq.DefineJob[*App]("conf.runat", opts, func(p map[string]any, ec *EC) (any, error) {
		return report(ec, "runat", p, map[string]any{"enqueued_before_ms": p["enqueued_before_ms"]})
	})
	opt := joobq.DefineJob[*App]("conf.opt", joobq.JobOptions{Queue: queue, UniqueTTLMs: 60000}, func(p map[string]any, ec *EC) (any, error) {
		return report(ec, "opt", p, map[string]any{"tag": p["tag"]})
	})
	uniqueSlow := joobq.DefineJob[*App]("conf.uniqueslow", joobq.JobOptions{Queue: queue, UniqueTTLMs: 60000}, func(p map[string]any, ec *EC) (any, error) {
		time.Sleep(2 * time.Second)
		return report(ec, "uniqueslow", p, map[string]any{"n": p["n"]})
	})
	jobs := []*joobq.JobDefinition[*App]{
		// #region job-define
		joobq.DefineJob[*App]("conf.context", opts, func(p map[string]any, ec *EC) (any, error) {
			return report(ec, "context", p, map[string]any{"app_marker": ec.App.Marker, "tenant": ec.Meta["tenant_id"], "x": p["x"]})
		}),
		// #endregion job-define
		// #region job-retry
		joobq.DefineJob[*App]("conf.retry", joobq.JobOptions{Queue: queue, Retries: 3}, func(p map[string]any, ec *EC) (any, error) {
			if ec.Task.Attempt < 3 {
				return nil, joobq.Errorf("transient failure on attempt %d", ec.Task.Attempt)
			}
			return report(ec, "retry", p, map[string]any{"attempt": ec.Task.Attempt})
		}),
		joobq.DefineJob[*App]("conf.dead", opts, func(p map[string]any, ec *EC) (any, error) {
			_, _ = report(ec, "dead_attempt", p, nil)
			return nil, joobq.NewNonRetryableError(fmt.Sprintf("permanent failure %v", p["probe"]))
		}),
		// #endregion job-retry
		joobq.DefineJob[*App]("conf.exhaust", joobq.JobOptions{Queue: queue, Retries: 1}, func(p map[string]any, ec *EC) (any, error) {
			return nil, joobq.Errorf("always failing %v", p["probe"])
		}),
		sealed,
		// #region job-delay
		joobq.DefineJob[*App]("conf.produce", opts, func(p map[string]any, ec *EC) (any, error) {
			before := nowMs() // before the call: the gateway counts the delay from when it receives it
			jid, err := sealed.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "card_number": p["card_number"], "enqueued_before_ms": before}, joobq.EnqueueOptions{DelayMs: 1500})
			if err != nil {
				return nil, err
			}
			return report(ec, "produce", p, map[string]any{"jid": jid})
		}),
		// #endregion job-delay
		runat,
		// #region job-run-at
		joobq.DefineJob[*App]("conf.produce_runat", opts, func(p map[string]any, ec *EC) (any, error) {
			before := nowMs() // before the call: run_at_ms is an absolute instant the gateway honours
			jid, err := runat.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "enqueued_before_ms": before}, joobq.EnqueueOptions{RunAtMs: before + 1500})
			if err != nil {
				return nil, err
			}
			return report(ec, "produce_runat", p, map[string]any{"jid": jid})
		}),
		// #endregion job-run-at
		opt,
		// #region job-options
		joobq.DefineJob[*App]("conf.produce_options", opts, func(p map[string]any, ec *EC) (any, error) {
			key := fmt.Sprintf("optkey-%v", p["probe"])
			if _, err := opt.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "tag": "first"},
				joobq.EnqueueOptions{ExpiresMs: 3600000, TimeoutMs: 60000, UniqueKey: key}); err != nil {
				return nil, err
			}
			// same unique key within its TTL: the gateway deduplicates this one
			if _, err := opt.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "tag": "second"},
				joobq.EnqueueOptions{UniqueKey: key}); err != nil {
				return nil, err
			}
			return report(ec, "produce_options", p, nil)
		}),
		// #endregion job-options
		joobq.DefineJob[*App]("conf.sched", opts, func(p map[string]any, ec *EC) (any, error) {
			return report(ec, "sched", p, nil)
		}),
		// #region schedule
		joobq.DefineJob[*App]("conf.register_sched", opts, func(p map[string]any, ec *EC) (any, error) {
			probe := p["probe"]
			res, err := ec.Client.RegisterSchedule(ec.Ctx, joobq.ScheduleInput{
				Name:    fmt.Sprintf("conf-sched-%s-%v", lang, probe),
				JobType: "conf.sched",
				Queue:   queue,
				Every:   "3 seconds",
				Payload: map[string]any{"probe": probe},
			})
			if err != nil {
				return nil, err
			}
			return report(ec, "register_sched", p, map[string]any{"id": res.ID})
		}),
		// #endregion schedule
		// #region rate-limit
		joobq.DefineJob[*App]("conf.ratelimit", opts, func(p map[string]any, ec *EC) (any, error) {
			key := fmt.Sprintf("rl-%v", p["probe"])
			r1, err := ec.Client.RateLimit(ec.Ctx, key, 2, 60000)
			if err != nil {
				return nil, err
			}
			r2, err := ec.Client.RateLimit(ec.Ctx, key, 2, 60000)
			if err != nil {
				return nil, err
			}
			r3, err := ec.Client.RateLimit(ec.Ctx, key, 2, 60000)
			if err != nil {
				return nil, err
			}
			return report(ec, "ratelimit", p, map[string]any{
				"allowed1": r1.Allowed, "allowed2": r2.Allowed, "allowed3": r3.Allowed, "retry3": r3.RetryAfterMs,
			})
		}),
		// #endregion rate-limit
		joobq.DefineJob[*App]("conf.batchmember", opts, func(p map[string]any, ec *EC) (any, error) {
			if fail, _ := p["fail"].(bool); fail {
				// non-retryable: the member is dead at once (MaxRetries 0 is not sent, so the gateway's default would retry)
				return nil, joobq.NewNonRetryableError("batch member failed on purpose")
			}
			return map[string]any{"n": p["n"]}, nil
		}),
		// #region batch
		joobq.DefineJob[*App]("conf.produce_batch", opts, func(p map[string]any, ec *EC) (any, error) {
			probe := p["probe"]
			members := []joobq.EnqueueJobInput{}
			for n := 1; n <= 3; n++ {
				members = append(members, joobq.EnqueueJobInput{Queue: queue, JobType: "conf.batchmember",
					Payload: map[string]any{"probe": probe, "n": n, "fail": n == 3}})
			}
			done := &joobq.EnqueueJobInput{Queue: queue, JobType: "conf.batchdone", Payload: map[string]any{"probe": probe}}
			res, err := ec.CreateBatch(members, joobq.BatchOptions{OnComplete: done, OnFailure: done,
				Description: fmt.Sprintf("conformance %v", probe)})
			if err != nil {
				return nil, err
			}
			return report(ec, "produce_batch", p, map[string]any{"batch_id": res.BatchID, "total": res.Total})
		}),
		joobq.DefineJob[*App]("conf.batchdone", opts, func(p map[string]any, ec *EC) (any, error) {
			batch, _ := p["batch"].(map[string]any) // {id, kind, total, succeeded, failed}
			id, _ := batch["id"].(string)
			status, err := ec.GetBatch(id)
			if err != nil {
				return nil, err
			}
			return report(ec, "batchdone", p, map[string]any{"kind": batch["kind"], "total": batch["total"],
				"succeeded": batch["succeeded"], "failed": batch["failed"], "status": status.Status})
		}),
		// #endregion batch
		// #region client-reads
		joobq.DefineJob[*App]("conf.wfclient", opts, func(p map[string]any, ec *EC) (any, error) {
			wf, _ := p["wf_id"].(string)
			doubled, err := ec.QueryWorkflow(wf, "doubled")
			if err != nil {
				return nil, err
			}
			run, err := ec.DescribeWorkflow(wf)
			if err != nil {
				return nil, err
			}
			events, err := ec.WorkflowHistory(wf, 0, 200)
			if err != nil {
				return nil, err
			}
			changed, err := ec.UpsertWorkflowAttributes(wf, map[string]any{"conf_tag": p["probe"]}, nil)
			if err != nil {
				return nil, err
			}
			if err := ec.SignalWorkflow(wf, "release", map[string]any{"by": p["probe"]}); err != nil {
				return nil, err
			}
			result, err := ec.WorkflowResult(wf, 20000)
			if err != nil {
				return nil, err
			}
			attrs, _ := changed["attributes"].(map[string]any)
			return report(ec, "wfclient", p, map[string]any{
				"doubled": doubled, "status": run["status"], "closed": run["closed"], "events": len(events),
				"tag": attrs["conf_tag"], "result_status": result["status"], "result_closed": result["closed"],
			})
		}),
		// #endregion client-reads
		// #region wf-update-client
		joobq.DefineJob[*App]("conf.wfupdate", opts, func(p map[string]any, ec *EC) (any, error) {
			wf, _ := p["wf_id"].(string)
			outcome, err := ec.UpdateWorkflow(wf, "echo", map[string]any{"v": p["probe"]}, "", 10000)
			if err != nil {
				return nil, err
			}
			result, _ := outcome["result"].(map[string]any)
			return report(ec, "wfupdate", p, map[string]any{"status": outcome["status"], "got": result["got"]})
		}),
		// #endregion wf-update-client
		uniqueSlow,
		// #region job-unique-mode
		joobq.DefineJob[*App]("conf.produce_unique", opts, func(p map[string]any, ec *EC) (any, error) {
			key := fmt.Sprintf("um-%v", p["probe"])
			if _, err := uniqueSlow.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "n": 1},
				joobq.EnqueueOptions{UniqueKey: key, UniqueMode: "until_executed"}); err != nil {
				return nil, err
			}
			// same key + mode while the first is still unexecuted: the gateway holds the lock
			if _, err := uniqueSlow.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "n": 2},
				joobq.EnqueueOptions{UniqueKey: key, UniqueMode: "until_executed"}); err != nil {
				return nil, err
			}
			return report(ec, "produce_unique", p, nil)
		}),
		// #endregion job-unique-mode
		joobq.DefineJob[*App]("conf.reenqueue_unique", opts, func(p map[string]any, ec *EC) (any, error) {
			key := fmt.Sprintf("um-%v", p["probe"])
			if _, err := uniqueSlow.EnqueueFrom(ec, map[string]any{"probe": p["probe"], "n": 3},
				joobq.EnqueueOptions{UniqueKey: key, UniqueMode: "until_executed"}); err != nil {
				return nil, err
			}
			return report(ec, "reenqueue_unique", p, nil)
		}),
		joobq.DefineJob[*App]("conf.slow", opts, func(p map[string]any, ec *EC) (any, error) {
			ms := num(p["ms"])
			if ms == 0 {
				ms = 2500
			}
			time.Sleep(time.Duration(ms) * time.Millisecond)
			return report(ec, "slow", p, nil)
		}),
		joobq.DefineJob[*App]("conf.mw", opts, func(p map[string]any, ec *EC) (any, error) {
			ec.App.Trace(ec.Task.ID, "handler")
			return map[string]any{"x": 1}, nil
		}),
		joobq.DefineJob[*App]("conf.mw_skip", opts, func(p map[string]any, ec *EC) (any, error) {
			if _, err := report(ec, "mw_skip_ran", p, nil); err != nil { // must never run: m2 does not call next
				return nil, err
			}
			return map[string]any{"ran": true}, nil
		}),
	}

	wf := func(kind string) *joobq.WorkflowBlueprint[*App] {
		return joobq.Workflow[*App](fmt.Sprintf("conf-%s-%s", kind, lang), joobq.WorkflowOptions{TaskQueue: wfQueue})
	}
	value := func(v int) func(map[string]any, *EC) (any, error) {
		return func(map[string]any, *EC) (any, error) { return map[string]any{"v": v}, nil }
	}
	ok := func(map[string]any, *EC) (any, error) { return map[string]any{"ok": true}, nil }
	branch := func(map[string]any, *EC) (any, error) {
		start := nowMs()
		time.Sleep(1500 * time.Millisecond)
		return map[string]any{"start_ms": start, "end_ms": nowMs()}, nil
	}
	timed := func(map[string]any, *EC) (any, error) {
		start := nowMs()
		time.Sleep(300 * time.Millisecond)
		return map[string]any{"start_ms": start, "end_ms": nowMs()}, nil
	}
	charge := func(map[string]any, *EC) (any, error) { return nil, joobq.NewNonRetryableError("card declined") }
	// #region wf-scope-activity
	// longStep runs until its scope is cancelled: ec.Heartbeat() answers true once a cancel was asked for.
	longStep := func(_ map[string]any, ec *EC) (any, error) {
		for range 150 {
			if cancelled, _ := ec.Heartbeat(); cancelled {
				return map[string]any{"stopped": true}, nil
			}
			time.Sleep(200 * time.Millisecond)
		}
		return map[string]any{"stopped": false}, nil
	}
	// #endregion wf-scope-activity
	// #region wf-update-handler
	rename := func(in map[string]any, _ *EC) (any, error) { return map[string]any{"renamed": in["name"]}, nil }
	// #endregion wf-update-handler
	workflows := []*joobq.WorkflowBlueprint[*App]{
		// #region wf-steps
		wf("steps").
			Step("a", func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"doubled": num(in["x"]) * 2, "marker": ec.App.Marker, "tenant": ec.Meta["tenant_id"]}, nil
			}, joobq.WithInput[*App](map[string]any{"x": joobq.Input("x")})).
			Step("b", func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"plus_one": num(in["v"]) + 1}, nil
			}, joobq.WithInput[*App](map[string]any{"v": joobq.Output("a", "doubled")})),
		// #endregion wf-steps
		// #region wf-retry
		wf("retry").Step("flaky", func(in map[string]any, ec *EC) (any, error) {
			calls := ec.Task.Attempt // the engine retries the step: its attempt number counts the calls
			if calls < 3 {
				return nil, joobq.Errorf("flaky call %d", calls)
			}
			return map[string]any{"calls": calls}, nil
		}, joobq.WithRetry[*App](joobq.RetryPolicy(3, 100, 2, 1000))),
		// #endregion wf-retry
		// #region wf-saga
		wf("saga").
			Step("reserve", func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"reservation": fmt.Sprintf("res-%v", in["probe"])}, nil
			}, joobq.WithInput[*App](map[string]any{"probe": joobq.Input("probe")}),
				joobq.WithCompensate[*App](joobq.Compensation[*App](func(in map[string]any, ec *EC) (any, error) {
					return map[string]any{"released": in["value"]}, nil
				}, joobq.Output("reserve", "reservation")))).
			Step("charge", charge),
		// #endregion wf-saga
		// #region wf-parallel
		wf("parallel").
			Parallel(func(b *joobq.WorkflowBlueprint[*App]) { b.Step("p1", value(1)).Step("p2", value(2)) }).
			Step("join", func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"sum": num(in["a"]) + num(in["b"])}, nil
			}, joobq.WithInput[*App](map[string]any{"a": joobq.Output("p1", "v"), "b": joobq.Output("p2", "v")})),
		// #endregion wf-parallel
		// #region wf-signal
		wf("signal").
			Step("before", func(map[string]any, *EC) (any, error) { return map[string]any{"ok": true}, nil }).
			WaitFor("approval", "approve", 60000).
			Step("after", func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"approved_by": in["by"]}, nil
			}, joobq.WithInput[*App](map[string]any{"by": joobq.Output("approval", "by")})),
		// #endregion wf-signal
		// #region wf-timer
		wf("timer").Timer("pause", 3000).Step("after", func(map[string]any, *EC) (any, error) {
			return map[string]any{"now_ms": nowMs()}, nil
		}),
		// #endregion wf-timer
		wf("resume").
			Step("first", func(_ map[string]any, ec *EC) (any, error) {
				return map[string]any{"attempt": ec.Task.Attempt, "pid": os.Getpid()}, nil
			}).
			Step("slow", func(_ map[string]any, ec *EC) (any, error) {
				if ec.Task.Attempt == 1 {
					time.Sleep(60 * time.Second)
				}
				return map[string]any{"attempt": ec.Task.Attempt}, nil
			}, joobq.WithRetry[*App](joobq.RetryPolicy(3, 100, 0, 0))),
		wf("overlap").Parallel(func(b *joobq.WorkflowBlueprint[*App]) { b.Step("s1", branch).Step("s2", branch) }),
		// #region wf-query
		wf("query").
			Step("a", func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"doubled": num(in["x"]) * 2}, nil
			}, joobq.WithInput[*App](map[string]any{"x": joobq.Input("x")})).
			WaitFor("hold", "release", 60000).
			Step("b", ok).
			Query("doubled", joobq.Output("a", "doubled")).
			Query("who", joobq.Input("who")).
			Query("released_by", joobq.Output("hold", "by")),
		// #endregion wf-query
		wf("blueprint").
			Step("first", ok, joobq.WithRetry[*App](joobq.RetryPolicy(2, 100, 2, 1000))).
			Parallel(func(b *joobq.WorkflowBlueprint[*App]) { b.Step("left", ok).Step("right", ok) }).
			WaitFor("gate", "go", 60000).
			Step("last", ok),
		// #region wf-after
		wf("after").Parallel(func(b *joobq.WorkflowBlueprint[*App]) {
			b.Step("a1", timed).Step("a2", timed, joobq.WithAfter[*App]("a1"))
		}),
		// #endregion wf-after
		// #region wf-non-retryable
		wf("nonretry").Step("decline", func(map[string]any, *EC) (any, error) { return nil, &CardDeclined{} },
			joobq.WithRetry[*App](joobq.RetryPolicy(5, 10, 0, 0).WithNonRetryable("CardDeclined"))),
		// #endregion wf-non-retryable
		// #region wf-heartbeat
		wf("heartbeat").Step("beat", func(_ map[string]any, ec *EC) (any, error) {
			// Attempt 1 never beats and is timed out by the heartbeat timeout; attempt 2 beats and finishes.
			if ec.Task.Attempt == 1 {
				time.Sleep(6 * time.Second)
				return map[string]any{"attempt": 1}, nil
			}
			for range 10 {
				_, _ = ec.Heartbeat()
				time.Sleep(200 * time.Millisecond)
			}
			return map[string]any{"attempt": ec.Task.Attempt}, nil
		}, joobq.WithHeartbeat[*App](2500), joobq.WithRetry[*App](joobq.RetryPolicy(2, 10, 0, 0))),
		// #endregion wf-heartbeat
		// #region wf-timeout
		joobq.Workflow[*App](fmt.Sprintf("conf-deadline-%s", lang), joobq.WorkflowOptions{TaskQueue: wfQueue, TimeoutMs: 1500}).
			Step("slow", func(map[string]any, *EC) (any, error) {
				time.Sleep(4 * time.Second)
				return map[string]any{"ok": true}, nil
			}),
		// #endregion wf-timeout
		// #region wf-only-if
		wf("cond").
			Step("check", func(map[string]any, *EC) (any, error) { return map[string]any{"go": false, "yes": true}, nil }).
			Step("skipped", ok, joobq.WithOnlyIf[*App](joobq.Output("check", "go"))).
			Step("ran", ok, joobq.WithOnlyIf[*App](joobq.Output("check", "yes"))),
		// #endregion wf-only-if
		// #region wf-child
		wf("parent").
			Step("pre", func(map[string]any, *EC) (any, error) { return map[string]any{"x": 5}, nil }).
			Child("kid", fmt.Sprintf("conf-steps-%s", lang),
				joobq.WithInput[*App](map[string]any{"x": joobq.Output("pre", "x")})),
		// #endregion wf-child
		// #region wf-continue-as-new
		wf("loop").
			Step("count", func(in map[string]any, ec *EC) (any, error) {
				n := int(num(in["n"])) + 1
				return map[string]any{"n": n, "more": n < 3}, nil
			}, joobq.WithInput[*App](map[string]any{"n": joobq.Input("n")})).
			ContinueAsNew(joobq.ContinueAsNewOptions{
				Input:  map[string]any{"n": joobq.Output("count", "n")},
				OnlyIf: joobq.Output("count", "more"),
			}),
		// #endregion wf-continue-as-new
		// #region wf-wait-compensation
		wf("waitsaga").
			TimerWith("hold", 300, joobq.WithCompensate[*App](joobq.Compensation[*App](func(in map[string]any, ec *EC) (any, error) {
				return map[string]any{"released_hold": in}, nil
			}, joobq.Output("hold")))).
			Step("charge", charge),
		// #endregion wf-wait-compensation
		// #region wf-scope
		wf("scoped").
			Scope("optional", func(s *joobq.WorkflowBlueprint[*App]) { s.Step("long", longStep, joobq.WithHeartbeat[*App](5000)) }).
			Step("after", ok),
		wf("shield").
			Step("charge", charge).
			Scope("cleanup", func(s *joobq.WorkflowBlueprint[*App]) { s.Step("tidy", ok) }, joobq.ScopeOptions{NonCancellable: true}),
		// #endregion wf-scope
		// #region wf-update
		wf("upd").
			WaitFor("hold", "go", 60000).
			Update("rename", joobq.UpdateOptions[*App]{Handler: rename, Validate: joobq.UpdateInput("name"), Message: "name is required"}).
			Update("echo", joobq.UpdateOptions[*App]{Result: map[string]any{"got": joobq.UpdateInput()}}),
		// #endregion wf-update
		// #region wf-change-gate
		wf("gated").
			Change("fmt", 0, 2).
			Step("old_way", ok, joobq.WithGate[*App](joobq.GateMax("fmt", 1))).
			Step("new_way", ok, joobq.WithGate[*App](joobq.GateMin("fmt", 2))),
		// #endregion wf-change-gate
	}

	// #region worker
	client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQ_SDK_TOKEN"))
	client.ServiceName = "conformance-" + lang
	worker := joobq.NewWorker[*App](client, os.Getenv("CONF_WORKER_ID"), []string{queue, wfQueue},
		&App{Marker: os.Getenv("CONF_APP_MARKER"), calls: map[string]int{}, traces: map[string][]string{}})
	worker.Concurrency = 8
	if ttl, err := strconv.ParseInt(os.Getenv("CONF_LEASE_TTL_MS"), 10, 64); err == nil {
		worker.LeaseTTLMs = ttl
	}
	for _, j := range jobs {
		worker.RegisterJob(j)
	}
	for _, w := range workflows {
		worker.RegisterWorkflow(w)
	}
	worker.Use(m1).Use(m2) // first registered = outermost
	if err := worker.Run(context.Background()); err != nil {
		fmt.Fprintln(os.Stderr, err)
	}
	// #endregion worker
}
