import type { HistoryEvent, HistoryEventType, StepView, WorkflowDetail } from '~/types/workflow'
import { deriveStateAt } from '~/utils/derive-state'
import { Prng } from '~/utils/prng'

const COMPENSATE = 'compensate:'

/** How one step behaves in the simulation. */
export interface StepSpec {
  id: string
  kind: 'activity' | 'signal' | 'timer' | 'child_workflow'
  depends_on: string[]
  activity?: string
  signal?: string
  /** Time spent running (or waiting, for timers and children), in ms. */
  duration_ms: [number, number]
  max_attempts: number
  backoff_ms: number
  /** Attempts that fail before one succeeds; `Infinity` never succeeds. */
  fails: number
  /** A failure that no retry can fix. */
  fatal?: boolean
  error?: { type: string; message: string }
  /** Activity that undoes this step. */
  compensate?: string
}

/** A simulated workflow: its recorded history plus the plan its steps follow. */
export interface SimWorkflow {
  base: WorkflowDetail
  specs: StepSpec[]
  events: HistoryEvent[]
  /** When the current phase of each step ends (ms since epoch). */
  due: Map<string, number>
  /** The run is asked to stop (and ends `timed_out`) once it has been open this long. */
  timeout_ms?: number
}

type Trigger = 'failure' | 'cancel' | 'timeout'

const terminal = (s: StepView) => s.status === 'completed' || s.status === 'skipped'

/**
 * A small stand-in for the real engine's decider: given the history so far it appends
 * the events that come next. It follows the same rules, so the mock's histories are
 * the ones the real engine would write.
 */
export class SimEngine {
  constructor(private readonly prng: Prng) {}

  /** Appends every event due by `now`; returns the new events. */
  advance(sim: SimWorkflow, now: number): HistoryEvent[] {
    const added: HistoryEvent[] = []
    for (let pass = 0; pass < 20; pass++) {
      const next = this.decide(sim, now)
      if (next.length === 0) break
      for (const e of next) added.push(this.record(sim, now, e.type, e.step_id, e.attempt, e.data))
    }
    return added
  }

  /** The earliest time something will happen without outside input. */
  nextDue(sim: SimWorkflow): number | null {
    const state = this.state(sim)
    if (this.closed(state.status)) return null
    const times = [...sim.due.entries()].filter(([id]) => this.isActive(state, id)).map(([, t]) => t)
    const deadline = this.deadline(sim, state)
    if (deadline !== null) times.push(deadline)
    return times.length ? Math.min(...times) : null
  }

  /** Appends an externally caused event (signal, cancel...) and lets the engine react. */
  external(sim: SimWorkflow, now: number, type: HistoryEventType, step_id: string | null = null, data: Record<string, unknown> | null = null): HistoryEvent[] {
    const first = this.record(sim, now, type, step_id, null, data)
    return [first, ...this.advance(sim, now)]
  }

  state(sim: SimWorkflow): WorkflowDetail {
    return deriveStateAt(sim.base, sim.events, Infinity)
  }

  // ---- decisions ------------------------------------------------------------------------

  private decide(sim: SimWorkflow, now: number): Pick<HistoryEvent, 'type' | 'step_id' | 'attempt' | 'data'>[] {
    const state = this.state(sim)
    if (this.closed(state.status)) return []
    if (state.compensating) return this.compensate(sim, state, now)
    if (state.cancel_requested) return this.unwind(sim, state, state.cancel_trigger ?? 'cancel', null)
    const deadline = this.deadline(sim, state)
    if (deadline !== null && deadline <= now) {
      return [{ type: 'workflow_cancel_requested', step_id: null, attempt: null, data: { reason: 'workflow timeout', trigger: 'timeout' } }]
    }

    const failed = state.steps.find((s) => s.status === 'failed' && !this.canRetry(sim, s))
    if (failed) return this.unwind(sim, state, 'failure', failed.error)
    return this.advanceSteps(sim, state, now)
  }

  private advanceSteps(sim: SimWorkflow, state: WorkflowDetail, now: number) {
    const out: ReturnType<SimEngine['decide']> = []
    for (const spec of sim.specs) {
      const step = state.steps.find((s) => s.id === spec.id)!
      const due = sim.due.get(spec.id) ?? Infinity
      switch (step.status) {
        case 'pending':
          if (spec.depends_on.every((d) => terminal(state.steps.find((s) => s.id === d)!))) out.push(...this.schedule(sim, spec, 1, now))
          break
        case 'scheduled':
          if (due <= now) {
            out.push({ type: 'step_started', step_id: spec.id, attempt: step.attempt, data: null })
            sim.due.set(spec.id, now + this.between(spec.duration_ms))
          }
          break
        case 'running':
          if (due <= now) out.push(...this.finishRunning(spec, step))
          break
        case 'failed':
          if (this.canRetry(sim, step)) out.push(...this.retry(sim, spec, step, now))
          break
        case 'retry_wait':
          if (due <= now) out.push(...this.schedule(sim, spec, step.attempt + 1, now))
          break
        default:
          break // waiting (signal), completed, skipped
      }
    }
    if (out.length === 0 && state.steps.every(terminal)) {
      const output = Object.fromEntries(state.steps.filter((s) => s.output != null).map((s) => [s.id, s.output]))
      out.push({ type: 'workflow_completed', step_id: null, attempt: null, data: { output } })
    }
    return out
  }

  private schedule(sim: SimWorkflow, spec: StepSpec, attempt: number, now: number): ReturnType<SimEngine['decide']> {
    switch (spec.kind) {
      case 'activity':
        sim.due.set(spec.id, now + this.prng.int(40, 400)) // time in the queue
        return [{ type: 'step_scheduled', step_id: spec.id, attempt, data: { kind: 'activity', activity: spec.activity, input: { step: spec.id } } }]
      case 'signal':
        sim.due.delete(spec.id)
        return [{ type: 'step_scheduled', step_id: spec.id, attempt, data: { kind: 'signal', signal: spec.signal } }]
      case 'timer': {
        const fire_at = now + this.between(spec.duration_ms)
        sim.due.set(spec.id, fire_at)
        return [{ type: 'timer_started', step_id: spec.id, attempt: 1, data: { timer_id: spec.id, fire_at } }]
      }
      case 'child_workflow':
        sim.due.set(spec.id, now + this.between(spec.duration_ms))
        return [{ type: 'child_workflow_started', step_id: spec.id, attempt: 1, data: { child_id: `${sim.base.id}/${spec.id}/1`, workflow: spec.activity } }]
    }
  }

  private finishRunning(spec: StepSpec, step: StepView): ReturnType<SimEngine['decide']> {
    if (spec.kind === 'timer') return [{ type: 'timer_fired', step_id: null, attempt: null, data: { timer_id: spec.id } }]
    const failing = step.attempt <= spec.fails
    if (spec.kind === 'child_workflow') {
      return [{ type: 'child_workflow_completed', step_id: spec.id, attempt: step.attempt, data: failing ? { status: 'failed' } : { status: 'completed', output: { ok: true } } }]
    }
    if (failing) {
      const error = spec.error ?? { type: 'RuntimeError', message: 'transient failure' }
      return [{ type: 'step_failed', step_id: spec.id, attempt: step.attempt, data: { ...error, retryable: !spec.fatal } }]
    }
    return [{ type: 'step_completed', step_id: spec.id, attempt: step.attempt, data: { output: this.output(spec) } }]
  }

  private retry(sim: SimWorkflow, spec: StepSpec, step: StepView, now: number): ReturnType<SimEngine['decide']> {
    const delay = spec.backoff_ms * 2 ** (step.attempt - 1)
    sim.due.set(spec.id, now + delay)
    return [{ type: 'step_retrying', step_id: spec.id, attempt: step.attempt, data: { next_attempt: step.attempt + 1, timer_id: `retry:${spec.id}:${step.attempt + 1}`, delay_ms: delay } }]
  }

  private canRetry(sim: SimWorkflow, step: StepView): boolean {
    const spec = sim.specs.find((s) => s.id === step.id)
    return !!spec && spec.kind === 'activity' && step.error?.retryable !== false && step.attempt < spec.max_attempts
  }

  /** When the run's timeout lapses; null without one, or once it is stopping anyway. */
  private deadline(sim: SimWorkflow, state: WorkflowDetail): number | null {
    const started = sim.events[0]?.ts
    if (sim.timeout_ms === undefined || started === undefined || state.cancel_requested || state.compensating || this.closed(state.status)) return null
    return started + sim.timeout_ms
  }

  // ---- failing, cancelling, compensating --------------------------------------------------------

  private compensable(sim: SimWorkflow, state: WorkflowDetail) {
    const order = sim.events.filter((e) => e.type === 'step_completed').map((e) => e.step_id)
    return sim.specs
      .filter((s) => s.compensate && state.steps.find((x) => x.id === s.id)?.status === 'completed')
      .sort((a, b) => order.lastIndexOf(b.id) - order.lastIndexOf(a.id))
  }

  private unwind(sim: SimWorkflow, state: WorkflowDetail, trigger: Trigger, error: unknown) {
    if (this.compensable(sim, state).length > 0) return [{ type: 'compensation_started' as const, step_id: null, attempt: null, data: { trigger, error } }]
    return [this.finish(trigger, error ?? state.failure)]
  }

  private compensate(sim: SimWorkflow, state: WorkflowDetail, now: number) {
    const started = sim.events.find((e) => e.type === 'compensation_started')?.data?.trigger
    const trigger: Trigger = started === 'cancel' || started === 'timeout' ? started : 'failure'
    const error = state.steps.find((s) => s.status === 'failed')?.error ?? state.failure
    for (const spec of this.compensable(sim, state)) {
      const id = COMPENSATE + spec.id
      const current = state.compensations.find((c) => c.id === id)
      if (!current || current.status === 'pending') {
        sim.due.set(id, now + this.prng.int(60, 300))
        return [{ type: 'step_scheduled' as const, step_id: id, attempt: 1, data: { kind: 'compensation', activity: spec.compensate } }]
      }
      const due = sim.due.get(id) ?? Infinity
      if (current.status === 'scheduled') return due <= now ? this.startCompensation(sim, id, now) : []
      if (current.status === 'running') return due <= now ? [{ type: 'step_completed' as const, step_id: id, attempt: 1, data: { output: 'undone' } }] : []
    }
    return [this.finish(trigger, error)]
  }

  private startCompensation(sim: SimWorkflow, id: string, now: number) {
    sim.due.set(id, now + this.prng.int(150, 700))
    return [{ type: 'step_started' as const, step_id: id, attempt: 1, data: null }]
  }

  private finish(trigger: Trigger, error: unknown) {
    if (trigger === 'timeout') return { type: 'workflow_timed_out' as const, step_id: null, attempt: null, data: null }
    return trigger === 'cancel'
      ? { type: 'workflow_cancelled' as const, step_id: null, attempt: null, data: null }
      : { type: 'workflow_failed' as const, step_id: null, attempt: null, data: { error } as Record<string, unknown> }
  }

  // ---- helpers ------------------------------------------------------------------------------------

  private record(sim: SimWorkflow, ts: number, type: HistoryEventType, step_id: string | null, attempt: number | null, data: Record<string, unknown> | null): HistoryEvent {
    const event: HistoryEvent = { seq: sim.events.length + 1, ts, type, step_id, attempt, data }
    sim.events.push(event)
    return event
  }

  private closed = (status: string) => !['pending', 'running'].includes(status)

  private isActive(state: WorkflowDetail, id: string): boolean {
    const step = [...state.steps, ...state.compensations].find((s) => s.id === id)
    return !!step && ['scheduled', 'running', 'retry_wait'].includes(step.status)
  }

  private between([min, max]: [number, number]): number {
    return this.prng.int(min, max)
  }

  private output(spec: StepSpec): unknown {
    return spec.kind === 'activity' ? { step: spec.id, ref: this.prng.uuid().slice(0, 8) } : null
  }
}
