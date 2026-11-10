"""Python conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md)."""

import hashlib
import inspect
import os
import sys
import threading
import time

# region sdk-install
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "..", "sdks", "python"))

from joobq import (  # noqa: E402
    JoobQClient, JoobQWorker, NonRetryableError, compensation, gate, input, job, output, retry_policy, update_input, workflow,
)
# endregion sdk-install

LANG = os.environ["CONF_LANG"]
QUEUE = os.environ["CONF_QUEUE"]
WF_QUEUE = os.environ["CONF_WF_QUEUE"]
RESULTS = os.environ["CONF_RESULTS_QUEUE"]


class App:
    """The application's container: what every handler must receive."""

    def __init__(self) -> None:
        self.marker = os.environ["CONF_APP_MARKER"]
        self.calls = {}
        self.traces = {}  # worker_middleware: task id -> what ran, in order
        self.lock = threading.Lock()

    def trace(self, task_id: str, mark: str) -> list:
        with self.lock:
            self.traces.setdefault(task_id, []).append(mark)
            return list(self.traces[task_id])

    def count(self, key: str) -> int:
        with self.lock:
            self.calls[key] = self.calls.get(key, 0) + 1
            return self.calls[key]


def now_ms() -> int:
    return int(time.time() * 1000)


def report(ctx, scenario, payload, **values):
    ctx.enqueue_job(RESULTS, "conf.result", {"scenario": scenario, "probe": payload.get("probe"), "now_ms": now_ms(), **values})


# region job-define
@job("conf.context", queue=QUEUE)
def context_job(payload, ctx):
    report(ctx, "context", payload, app_marker=ctx.app.marker, tenant=ctx.context.get("tenant_id"), x=payload.get("x"))
# endregion job-define


# region job-retry
@job("conf.retry", queue=QUEUE, retries=3)
def retry_job(payload, ctx):
    if ctx.attempt < 3:
        raise RuntimeError(f"transient failure on attempt {ctx.attempt}")
    report(ctx, "retry", payload, attempt=ctx.attempt)


@job("conf.dead", queue=QUEUE)
def dead_job(payload, ctx):
    report(ctx, "dead_attempt", payload)
    raise NonRetryableError(f"permanent failure {payload['probe']}")
# endregion job-retry


@job("conf.exhaust", queue=QUEUE, retries=1)
def exhaust_job(payload, ctx):
    raise RuntimeError(f"always failing {payload['probe']}")


# region job-sealed
@job("conf.sealed", queue=QUEUE, encrypted_fields=["card_number"])
def sealed_job(payload, ctx):
    report(ctx, "sealed", payload, card_sha256=hashlib.sha256(payload["card_number"].encode()).hexdigest(),
           enqueued_before_ms=payload.get("enqueued_before_ms"))
# endregion job-sealed


# region job-delay
@job("conf.produce", queue=QUEUE)
def produce_job(payload, ctx):
    before = now_ms()  # before the call: the gateway counts the delay from when it receives it
    res = ctx.enqueue(sealed_job, {"probe": payload["probe"], "card_number": payload["card_number"], "enqueued_before_ms": before},
                      delay_ms=1500)
    report(ctx, "produce", payload, jid=res["jid"])
# endregion job-delay


@job("conf.slow", queue=QUEUE)
def slow_job(payload, ctx):
    time.sleep(payload.get("ms", 2500) / 1000.0)
    report(ctx, "slow", payload)


@job("conf.runat", queue=QUEUE)
def runat_job(payload, ctx):
    report(ctx, "runat", payload, enqueued_before_ms=payload.get("enqueued_before_ms"))


# region job-run-at
@job("conf.produce_runat", queue=QUEUE)
def produce_runat_job(payload, ctx):
    before = now_ms()  # before the call: the gateway schedules at the absolute run_at_ms
    res = ctx.enqueue(runat_job, {"probe": payload["probe"], "enqueued_before_ms": before}, run_at_ms=before + 1500)
    report(ctx, "produce_runat", payload, jid=res["jid"])
# endregion job-run-at


@job("conf.opt", queue=QUEUE)
def opt_job(payload, ctx):
    report(ctx, "opt", payload, tag=payload.get("tag"))


@job("conf.sched", queue=QUEUE)
def sched_job(payload, ctx):
    report(ctx, "sched", payload)


# region rate-limit
@job("conf.ratelimit", queue=QUEUE)
def ratelimit_job(payload, ctx):
    key = "rl-" + payload["probe"]
    r = [ctx.rate_limit(key, 2, 60000) for _ in range(3)]
    report(ctx, "ratelimit", payload, allowed1=r[0].get("allowed"), allowed2=r[1].get("allowed"),
           allowed3=r[2].get("allowed"), retry3=r[2].get("retry_after_ms"))
# endregion rate-limit


@job("conf.uniqueslow", queue=QUEUE)
def uniqueslow_job(payload, ctx):
    time.sleep(2.0)
    report(ctx, "uniqueslow", payload, n=payload.get("n"))


# region job-unique-mode
@job("conf.produce_unique", queue=QUEUE)
def produce_unique_job(payload, ctx):
    probe = payload["probe"]
    key = "um-" + probe
    # n=1 acquires the until_executed lock and runs ~2s; n=2 reuses the key while n=1 is pending/running → deduplicated.
    ctx.enqueue_job(QUEUE, "conf.uniqueslow", {"probe": probe, "n": 1}, unique_key=key, unique_mode="until_executed")
    ctx.enqueue_job(QUEUE, "conf.uniqueslow", {"probe": probe, "n": 2}, unique_key=key, unique_mode="until_executed")
    report(ctx, "produce_unique", payload)
# endregion job-unique-mode


@job("conf.reenqueue_unique", queue=QUEUE)
def reenqueue_unique_job(payload, ctx):
    probe = payload["probe"]
    key = "um-" + probe
    # Enqueued after n=1 has completed; the lock was released on completion, so n=3 is accepted and runs.
    ctx.enqueue_job(QUEUE, "conf.uniqueslow", {"probe": probe, "n": 3}, unique_key=key, unique_mode="until_executed")
    report(ctx, "reenqueue_unique", payload)


@job("conf.batchmember", queue=QUEUE)
def batchmember_job(payload, ctx):
    if payload.get("fail"):
        raise RuntimeError("batch member failed on purpose")
    return {"n": payload.get("n")}


# region batch
@job("conf.produce_batch", queue=QUEUE)
def produce_batch_job(payload, ctx):
    probe = payload["probe"]
    members = [{"queue": QUEUE, "job_type": "conf.batchmember", "payload": {"probe": probe, "n": n, "fail": n == 3},
                "max_retries": 0} for n in (1, 2, 3)]
    done = {"queue": QUEUE, "job_type": "conf.batchdone", "payload": {"probe": probe}}
    res = ctx.create_batch(members, on_complete=done, on_failure=done, description="conformance " + probe)
    report(ctx, "produce_batch", payload, batch_id=res["batch_id"], total=res["total"])


@job("conf.batchdone", queue=QUEUE)
def batchdone_job(payload, ctx):
    batch = payload["batch"]  # {id, kind, total, succeeded, failed}
    status = ctx.get_batch(batch["id"])["status"]
    report(ctx, "batchdone", payload, kind=batch["kind"], total=batch["total"], succeeded=batch["succeeded"],
           failed=batch["failed"], status=status)
# endregion batch


# region schedule
@job("conf.register_sched", queue=QUEUE)
def register_sched_job(payload, ctx):
    probe = payload["probe"]
    res = ctx.register_schedule("conf-sched-" + LANG + "-" + probe, "conf.sched", QUEUE,
                                every="3 seconds", payload={"probe": probe})
    report(ctx, "register_sched", payload, id=res.get("id"))
# endregion schedule


# region job-options
@job("conf.produce_options", queue=QUEUE)
def produce_options_job(payload, ctx):
    probe = payload["probe"]
    key = "optkey-" + probe
    r1 = ctx.enqueue_job(QUEUE, "conf.opt", {"probe": probe, "tag": "first"},
                         expires_ms=3_600_000, timeout_ms=60_000, unique_key=key, unique_ttl_ms=60_000)
    r2 = ctx.enqueue_job(QUEUE, "conf.opt", {"probe": probe, "tag": "second"},
                         unique_key=key, unique_ttl_ms=60_000)
    report(ctx, "produce_options", payload, status1=r1.get("status"), status2=r2.get("status"))
# endregion job-options


# region client-reads
@job("conf.wfclient", queue=QUEUE)
def wfclient_job(payload, ctx):
    wf = payload["wf_id"]
    doubled = ctx.query_workflow(wf, "doubled")
    run = ctx.describe_workflow(wf)
    events = ctx.workflow_history(wf)
    changed = ctx.upsert_workflow_attributes(wf, set={"conf_tag": payload["probe"]})
    ctx.signal_workflow(wf, "release", {"by": payload["probe"]})
    result = ctx.workflow_result(wf, wait_ms=20000)
    report(ctx, "wfclient", payload, doubled=doubled, status=run.get("status"), closed=run.get("closed"),
           events=len(events), tag=(changed.get("attributes") or {}).get("conf_tag"),
           result_status=result.get("status"), result_closed=result.get("closed"))
# endregion client-reads


# region wf-update-client
@job("conf.wfupdate", queue=QUEUE)
def wfupdate_job(payload, ctx):
    outcome = ctx.update_workflow(payload["wf_id"], "echo", {"v": payload["probe"]}, wait_ms=10000)
    report(ctx, "wfupdate", payload, status=outcome.get("status"), got=(outcome.get("result") or {}).get("got"))
# endregion wf-update-client


MW_TASKS = ("conf.mw", "conf.mw_skip")


# region middleware
def m1(ctx, nxt):
    """Outer middleware: runs first, reports what ran inside it and the output it got back."""
    if ctx.task.name not in MW_TASKS:
        return nxt()
    ctx.app.trace(ctx.task.id, "m1")
    out = nxt()
    report(ctx, "mw", ctx.task.payload, trace=ctx.app.traces[ctx.task.id], output=out)
    return out


def m2(ctx, nxt):
    """Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next."""
    if ctx.task.name not in MW_TASKS:
        return nxt()
    ctx.app.trace(ctx.task.id, "m2")
    if ctx.task.name == "conf.mw_skip":
        return {"skipped": True}
    return {"wrapped": nxt()}
# endregion middleware


@job("conf.mw", queue=QUEUE)
def mw_job(payload, ctx):
    ctx.app.trace(ctx.task.id, "handler")
    return {"x": 1}


@job("conf.mw_skip", queue=QUEUE)
def mw_skip_job(payload, ctx):
    report(ctx, "mw_skip_ran", payload)  # must never run: m2 does not call next
    return {"ran": True}


def step_a(inp, ctx):
    return {"doubled": inp["x"] * 2, "marker": ctx.app.marker, "tenant": ctx.context.get("tenant_id")}


def step_b(inp, ctx):
    return {"plus_one": inp["v"] + 1}


def flaky(inp, ctx):
    calls = ctx.attempt  # the engine retries the step: its attempt number counts the calls
    if calls < 3:
        raise RuntimeError(f"flaky call {calls}")
    return {"calls": calls}


def reserve(inp, ctx):
    return {"reservation": "res-" + inp["probe"]}


def release(inp, ctx):
    return {"released": inp}


def charge(inp, ctx):
    raise NonRetryableError("card declined")


def value(v):
    return lambda inp, ctx: {"v": v}


def join(inp, ctx):
    return {"sum": inp["a"] + inp["b"]}


def before(inp, ctx):
    return {"ok": True}


def approved(inp, ctx):
    return {"approved_by": inp["by"]}


def after_timer(inp, ctx):
    return {"now_ms": now_ms()}


def first(inp, ctx):
    return {"attempt": ctx.attempt, "pid": os.getpid()}


def slow_step(inp, ctx):
    if ctx.attempt == 1:
        time.sleep(60)
    return {"attempt": ctx.attempt}


def branch(inp, ctx):
    start = now_ms()
    time.sleep(1.5)
    return {"start_ms": start, "end_ms": now_ms()}


def doubled(inp, ctx):
    return {"doubled": inp["x"] * 2}


def ok(inp, ctx):
    return {"ok": True}


# region wf-non-retryable-error
class CardDeclined(Exception):
    """A failure the `nonretry` workflow lists as non-retryable: its class name is the error type the engine matches."""
# endregion wf-non-retryable-error


def timed(inp, ctx):
    start = now_ms()
    time.sleep(0.3)
    return {"start_ms": start, "end_ms": now_ms()}


def declined(inp, ctx):
    raise CardDeclined("card declined")


# region wf-heartbeat-activity
def beating(inp, ctx):
    # Attempt 1 never beats and is timed out by heartbeat_ms; attempt 2 beats and finishes.
    if ctx.attempt == 1:
        time.sleep(6)
        return {"attempt": ctx.attempt}
    for _ in range(10):
        ctx.heartbeat()
        time.sleep(0.2)
    return {"attempt": ctx.attempt}
# endregion wf-heartbeat-activity


def sleepy(inp, ctx):
    time.sleep(4)
    return {"ok": True}


def check(inp, ctx):
    return {"go": False, "yes": True}


def pre(inp, ctx):
    return {"x": 5}


def count(inp, ctx):
    n = inp["n"] + 1
    return {"n": n, "more": n < 3}


def release_hold(inp, ctx):
    return {"released_hold": inp}


# region wf-scope-activity
def long_step(inp, ctx):
    # Runs until its scope is cancelled: ctx.heartbeat() answers True once a cancel was asked for.
    for _ in range(150):
        if ctx.heartbeat():
            return {"stopped": True}
        time.sleep(0.2)
    return {"stopped": False}
# endregion wf-scope-activity


# region wf-update-handler
def rename(inp, ctx):
    return {"renamed": inp["name"]}
# endregion wf-update-handler


def blueprints():
    def wf(kind):
        return workflow(f"conf-{kind}-{LANG}", task_queue=WF_QUEUE)

    return [
        # region wf-steps
        wf("steps").step("a", step_a, input={"x": input("x")}).step("b", step_b, input={"v": output("a", "doubled")}),
        # endregion wf-steps
        # region wf-retry
        wf("retry").step("flaky", flaky, retry=retry_policy(attempts=3, initial_ms=100)),
        # endregion wf-retry
        # region wf-saga
        wf("saga").step("reserve", reserve, input={"probe": input("probe")},
                        compensate=compensation(release, input=output("reserve", "reservation")))
                  .step("charge", charge),
        # endregion wf-saga
        # region wf-parallel
        wf("parallel").parallel(lambda b: b.step("p1", value(1)).step("p2", value(2)))
                      .step("join", join, input={"a": output("p1", "v"), "b": output("p2", "v")}),
        # endregion wf-parallel
        # region wf-signal
        wf("signal").step("before", before).wait_for("approval", signal="approve", timeout_ms=60000)
                    .step("after", approved, input={"by": output("approval", "by")}),
        # endregion wf-signal
        # region wf-timer
        wf("timer").timer("pause", for_ms=3000).step("after", after_timer),
        # endregion wf-timer
        wf("resume").step("first", first).step("slow", slow_step, retry=retry_policy(attempts=3, initial_ms=100)),
        wf("overlap").parallel(lambda b: b.step("s1", branch).step("s2", branch)),
        # region wf-query
        wf("query").step("a", doubled, input={"x": input("x")}).wait_for("hold", signal="release", timeout_ms=60000)
                   .step("b", ok)
                   .query("doubled", output("a", "doubled")).query("who", input("who"))
                   .query("released_by", output("hold", "by")),
        # endregion wf-query
        wf("blueprint").step("first", ok, retry=retry_policy(attempts=2, initial_ms=100))
                       .parallel(lambda b: b.step("left", ok).step("right", ok))
                       .wait_for("gate", signal="go", timeout_ms=60000).step("last", ok),
        # region wf-after
        wf("after").parallel(lambda b: b.step("a1", timed).step("a2", timed, after=["a1"])),
        # endregion wf-after
        # region wf-non-retryable
        wf("nonretry").step("decline", declined,
                            retry=retry_policy(attempts=5, initial_ms=10, non_retryable=["CardDeclined"])),
        # endregion wf-non-retryable
        # region wf-heartbeat
        wf("heartbeat").step("beat", beating, heartbeat_ms=2500, retry=retry_policy(attempts=2, initial_ms=10)),
        # endregion wf-heartbeat
        # region wf-timeout
        workflow(f"conf-deadline-{LANG}", task_queue=WF_QUEUE, timeout_ms=1500).step("slow", sleepy),
        # endregion wf-timeout
        # region wf-only-if
        wf("cond").step("check", check).step("skipped", ok, only_if=output("check", "go"))
                  .step("ran", ok, only_if=output("check", "yes")),
        # endregion wf-only-if
        # region wf-child
        wf("parent").step("pre", pre).child("kid", f"conf-steps-{LANG}", input={"x": output("pre", "x")}),
        # endregion wf-child
        # region wf-continue-as-new
        wf("loop").step("count", count, input={"n": input("n")})
                  .continue_as_new(input={"n": output("count", "n")}, only_if=output("count", "more")),
        # endregion wf-continue-as-new
        # region wf-wait-compensation
        wf("waitsaga").timer("hold", for_ms=300, compensate=compensation(release_hold, input=output("hold")))
                      .step("charge", charge),
        # endregion wf-wait-compensation
        # region wf-scope
        wf("scoped").scope("optional", lambda s: s.step("long", long_step, heartbeat_ms=5000))
                    .step("after", ok),
        wf("shield").step("charge", charge)
                    .scope("cleanup", lambda s: s.step("tidy", ok), non_cancellable=True),
        # endregion wf-scope
        # region wf-update
        wf("upd").wait_for("hold", signal="go", timeout_ms=60000)
                 .update("rename", rename, validate=update_input("name"), message="name is required")
                 .update("echo", result={"got": update_input()}),
        # endregion wf-update
        # region wf-change-gate
        wf("gated").change("fmt", max=2)
                   .step("old_way", ok, gate=gate("fmt", max=1))
                   .step("new_way", ok, gate=gate("fmt", min=2)),
        # endregion wf-change-gate
    ]


# region worker
def main():
    client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQ_SDK_TOKEN"])
    options = {"app_context": App(), "concurrency": 8, "service_name": f"conformance-{LANG}"}
    if "lease_ttl_ms" in inspect.signature(JoobQWorker.__init__).parameters:
        options["lease_ttl_ms"] = int(os.environ.get("CONF_LEASE_TTL_MS", "30000"))
    worker = JoobQWorker(client, os.environ["CONF_WORKER_ID"], [QUEUE, WF_QUEUE], **options)
    for j in (context_job, retry_job, dead_job, exhaust_job, sealed_job, produce_job, slow_job, runat_job,
              produce_runat_job, opt_job, produce_options_job, sched_job, register_sched_job, ratelimit_job,
              uniqueslow_job, produce_unique_job, reenqueue_unique_job, batchmember_job, produce_batch_job,
              batchdone_job, wfclient_job, wfupdate_job, mw_job, mw_skip_job):
        worker.register_job(j)
    for bp in blueprints():
        worker.register_workflow(bp)
    worker.use(m1).use(m2)  # first registered = outermost
    worker.start()
# endregion worker


if __name__ == "__main__":
    main()
