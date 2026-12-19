// The saga / signal simulator (#workflows and the console's workflow view). It replays, on timers and with no
// randomness, the two workflows of the conformance workers (examples/conformance/<lang>/, the regions shown in the
// hero's "Durable Workflow & Saga" tab):
//   conf-signal: step "before" -> wait_for "approval" (signal "approve", timeout 60 s) -> step "after"
//   conf-saga:   step "reserve" (compensate: release) -> step "charge", which raises NonRetryableError("card declined")
// Event names are JoobQ Pro's EventType values (the joobq shard) as the console shows them (snake_case, frontend/types/workflow.ts).
// Audit rows are what JoobQUI's audit recorder writes (src/handlers/api/audit_recorder.cr): a call that names no action
// is recorded as `METHOD /path` with the path as its target, and the outcome is success, failure or denied.
// Compensation is the engine's own work: it is in the run's history, never an audit row (no one called the API).

import { retry } from './retry';
export type SimStepTone = 'activity' | 'signal' | 'compensation';

export interface SimStep {
  id: string;
  label: string;
  /** Mono line under the label: what the definition says about the step. */
  detail: string;
  kind: SimStepTone;
}

export interface SimScenario {
  id: 'happy' | 'saga';
  label: string;
  workflow: string;
  run: string;
  summary: string;
  steps: SimStep[];
}

export const sim = {
  eyebrow: 'Simulate execution',
  note: 'A deterministic replay of the conformance workflows, in your browser. Nothing is sent anywhere.',
  timeoutSeconds: 60,
  operator: { actor: 'lin@example.com', role: 'operator' },
  scenarios: [
    {
      id: 'happy',
      label: 'Happy path + signal approval',
      workflow: 'conf-signal-python',
      run: 'conf-signal-python-7d2e',
      summary: 'The run parks on `wait_for "approval"` without holding a worker, until an operator sends the `approve` signal.',
      steps: [
        { id: 'before', label: 'before', detail: 'step · activity', kind: 'activity' },
        { id: 'approval', label: 'approval', detail: 'wait_for signal: "approve" · 60 s', kind: 'signal' },
        { id: 'after', label: 'after', detail: 'input: steps.approval.output.by', kind: 'activity' },
      ],
    },
    {
      id: 'saga',
      label: 'Failure + saga compensation',
      workflow: 'conf-saga-python',
      run: 'conf-saga-python-91b4',
      summary: '`charge` raises `NonRetryableError`, so the engine undoes the completed steps, newest first: `release` gives the reservation back.',
      steps: [
        { id: 'reserve', label: 'reserve', detail: 'compensate: release', kind: 'activity' },
        { id: 'charge', label: 'charge', detail: 'NonRetryableError("card declined")', kind: 'activity' },
        { id: 'release', label: 'release', detail: 'compensation of reserve', kind: 'compensation' },
      ],
    },
  ] satisfies SimScenario[],
};

// The left card of #workflows: a job next to a workflow. Sources: docs/site/develop/jobs.md and dead-letters.md (retries
// with backoff, then the dead-letter set), docs/site/develop/workflows/{sagas,signals-timers}.md, features.ts (replay).
export const workflowContrast = {
  job: {
    label: 'Fire-and-forget job',
    steps: ['enqueue', 'perform', 'retry · backoff', 'dead letter'],
    body: `A job is one unit of work: it is retried with ${retry.noun}, then kept in the dead-letter set with its error. Undoing what earlier jobs already did is left to your code.`,
  },
  workflow: {
    label: 'Durable workflow',
    history: [
      { name: 'workflow_started', tone: 'pro' },
      { name: 'step_completed', tone: 'ok' },
      { name: 'step_failed', tone: 'err' },
      { name: 'compensation_started', tone: 'warn' },
      { name: 'step_completed', tone: 'ok' },
      { name: 'workflow_failed', tone: 'err' },
    ],
    body: 'A workflow is a declared graph whose state is a fold of an append-only history in Redis. The engine decides every step, so a crashed worker loses nothing Redis kept.',
  },
  points: [
    { id: 'saga', tone: 'warn', title: 'Saga compensation on failure', body: 'A step that fails for good runs the compensations of the completed steps, newest first; then the run is `failed`.' },
    { id: 'signal', tone: 'pro', title: 'Signals with timeouts', body: '`wait_for` parks the run without holding a worker; with no signal in time the engine records `StepTimedOut`.' },
    { id: 'replay', tone: 'accent', title: 'Deterministic replay', body: '`replay(history, definition)` re-decides a recorded history against new code and reports the first divergence.' },
  ] as { id: 'saga' | 'signal' | 'replay'; tone: string; title: string; body: string }[],
  cta: { label: 'Read the workflow guide', href: '/docs/develop/workflows/' },
};
