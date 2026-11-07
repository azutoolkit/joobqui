# Durable workflows

<ProNote feature="Workflows" />

A workflow is code: a **blueprint** of nodes (steps, parallel groups, sequences, signal waits, timers) and the queries it
answers. With a Pro key **the joobq-pro engine conducts every run**, as it does a Crystal workflow's: it decides each step
(dependencies, retries with backoff, compensation, waits, the workflow timeout) and keeps the run's history in Redis, so a
run survives any worker crash.

## Define a workflow

A step names a handler and its input. Inputs are **references** resolved against the run's input and the outputs of the
steps before: `input()`, `input("k")`, `output("step")`, `output("step", "k")`, `ref("steps.a.output.k")`. A reference to
an unknown or a later step is an error when the blueprint is built.

<!--@include: ../../snippets/wf-steps.md-->

## What happens to it

1. When the worker starts, before it registers itself, it sends each workflow's blueprint (`POST /sdk/blueprints`). The
   gateway keeps the blueprint's fields, checks them (unique node names, references to steps it has, no reserved names),
   and versions it by the SHA-256 of its canonical JSON. A known hash changes nothing; a new one is kept beside the old ones
   (the newest 50) and runs started from then on use it, while runs in flight keep theirs.
2. The gateway compiles the blueprint into an engine definition on the blueprint's `task_queue`. A start's own `task_queue`
   is ignored: the blueprint's applies.
3. The engine sends each step to the workers of that queue as a task of its own: `kind: "activity"` named
   `<workflow>/<step>` (or `kind: "compensation"`, `<workflow>/<step>/compensate`), with the run's input as `payload` and
   the finished steps' outputs as `checkpoints`. The worker resolves the step's references and runs the handler **once**,
   then completes or fails the task like a job.
4. The run's output is the engine's: each step's output by name.

```mermaid
sequenceDiagram
  autonumber
  participant W as SDK worker (task_queue)
  participant P as Producer (SDK client)
  participant G as SDK gateway
  participant E as joobq-pro engine (in the server)
  participant R as Redis
  W->>G: POST /sdk/blueprints (versioned by SHA-256)
  P->>G: POST /sdk/workflows {name, input}
  G->>E: start a run of the blueprint on its task_queue
  loop every step the engine decides
    E->>R: history event, the step put on the task_queue
    W->>G: POST /sdk/tasks/poll
    G-->>W: task kind "activity", workflow/step, payload and checkpoints
    W->>W: resolve the references, run the handler once
    W->>G: ack: complete with the output, or fail
    G->>E: the step completed or failed
    Note over E: next step, a retry by the step's policy, or compensation
  end
  E->>R: run completed: each step's output by name
  P->>G: GET /sdk/workflows/:id/result
```

<p class="diagram-caption">The engine decides; the worker only runs steps. A worker that dies holding a step loses its
lease, and the engine retries the step if it declares retries.</p>

A blueprint whose name a Crystal workflow already uses is refused with `409`; a reference to an unknown step, a duplicate
or reserved name (the step `execute`, the signal `joobqui.sdk.execute`) or a query named `state` or `steps` is `422`.

## Start a run

`POST /api/v1/sdk/workflows {name, input?, context?, id?, task_queue?, search_attributes?, build?}` answers
`201 {id, created, status}`; starting a known id is a no-op (`created: false`). The SDK methods are `start_workflow`
(Python, Ruby, Rust), `startWorkflow` (TypeScript, Java, PHP), `StartWorkflow` (Go) and `StartWorkflowAsync` (.NET); the
Python client also has `start(blueprint, input)`. The console starts runs with `POST /api/v1/workflows`.

## Recovery

A worker that dies holding a step loses its lease, which fails that attempt as retryable (`LeaseExpired`): the step runs
again after a crash **only if it declares retries**, as in Crystal. One attempt of a step may run up to 24 hours (a dead
worker is noticed sooner, by its lease). `script/sdk-conformance` (`wf_resume`) kills a worker (SIGKILL) in the middle of a step,
restarts it, and checks that the finished step is not run again and the interrupted one completes on a later attempt.

## Versions that must match

Every process that conducts joobq-pro workflows on the same Redis (Crystal workers included) must run **joobq-pro 0.4.1 or
later**. Runs started before the engine conducted SDK workflows (`JOOBQUI_WORKFLOW_ENGINE=false`, or an earlier version)
still arrive as one `kind: "workflow"` task that the SDK worker conducts itself. Queue names starting with `wf_activities`
are the engine's and are refused for jobs, schedules and polls.

## Without a Pro key

`POST /sdk/blueprints`, `POST /sdk/workflows`, the signal and the client reads answer `402 pro_required`; the console's
workflow pages and routes are not served. Jobs keep running.
