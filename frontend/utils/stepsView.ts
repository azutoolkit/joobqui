// The "Steps" view of a run: a vertical step list next to the event history, as on the website's console mock-up.
// Step states come from the store's `view`, which `deriveStateAt` already folds up to the scrubbed event, so the
// list shows the run as of the chosen seq. Payloads are shown as their keys only, never their values.
import type { HistoryEvent, StepView } from '~/types/workflow'
import { eventNote } from '~/utils/workflowOps'

export type EventTone = 'success' | 'danger' | 'warning' | 'active' | 'muted'

/** Green for progress, red for failures, amber for retries and waits, blue for in-flight, grey for the rest. */
export function eventTone(type: string): EventTone {
  if (/failed|timed_out|terminated|rejected|compensation_failed/.test(type)) return 'danger'
  if (/retrying|cancel|compensation_started|continued_as_new/.test(type)) return 'warning'
  if (/started$|scheduled|completed|fired|received|skipped/.test(type) && type !== 'step_started') return 'success'
  if (type === 'step_started' || type === 'step_heartbeat') return 'active'
  return 'muted'
}

export const EVENT_TONE_CLASS: Record<EventTone, string> = {
  success: 'text-success',
  danger: 'text-danger',
  warning: 'text-warning',
  active: 'text-active',
  muted: 'text-muted-foreground',
}

/** `step_completed` -> `StepCompleted`, the engine's own name for it. */
export const eventTypeName = (type: string): string => type.split('_').map((w) => w.charAt(0).toUpperCase() + w.slice(1)).join('')

/** `{order, amount}`: the keys of a payload, never its values. */
export function keysOf(value: unknown): string {
  if (value && typeof value === 'object' && !Array.isArray(value)) return `{${Object.keys(value).join(', ')}}`
  if (Array.isArray(value)) return `[${value.length}]`
  return value === null || value === undefined ? '' : typeof value
}

const ms = (v: unknown): string => (typeof v === 'number' ? (v >= 1000 ? `${+(v / 1000).toFixed(1)}s` : `${v}ms`) : '')
const str = (v: unknown): string => (typeof v === 'string' ? v : '')

/** The muted line under an event: input / output keys, attempt, error message, backoff, what a step waits for. */
export function eventDetail(event: HistoryEvent): string {
  const d = event.data ?? {}
  switch (event.type) {
    case 'workflow_started':
      return d.input !== undefined ? `input ${keysOf(d.input)}` : ''
    case 'step_scheduled':
      if (d.kind === 'signal' && d.signal) return `waits for signal ${str(d.signal)}`
      return event.attempt ? `attempt ${event.attempt}` : ''
    case 'step_started':
      return event.attempt ? `attempt ${event.attempt}` : ''
    case 'step_completed':
    case 'workflow_completed':
      return d.output !== undefined ? `output ${keysOf(d.output)}` : ''
    case 'step_failed':
    case 'workflow_failed':
      return str(d.message) || str((d.error as Record<string, unknown> | undefined)?.message) || str(d.type)
    case 'step_retrying':
      return [ms(d.delay_ms) && `backoff ${ms(d.delay_ms)}`, typeof d.next_attempt === 'number' ? `attempt ${d.next_attempt} next` : ''].filter(Boolean).join(' · ')
    case 'timer_started':
      return typeof d.fire_at === 'number' ? `fires in ${ms(Math.max(0, d.fire_at - event.ts))}` : ''
    case 'signal_received':
      return str(d.signal) || str(d.name) ? `signal ${str(d.signal) || str(d.name)}` : ''
    default:
      return eventNote(event)
  }
}

export type StepDot = 'done' | 'current' | 'failed' | 'pending'

/** The timeline dot: filled when done, an accent ring while running or waiting, red when failed, grey before it starts. */
export function stepDot(step: StepView): StepDot {
  if (step.compensated || ['failed'].includes(step.status)) return 'failed'
  if (['completed', 'skipped', 'cancelled'].includes(step.status)) return 'done'
  if (['running', 'waiting', 'retry_wait', 'scheduled'].includes(step.status)) return 'current'
  return 'pending'
}

/** The muted second line of a step card: `activity · attempt 2`, `signal · signal: approve`, `timer`. */
export function stepDetail(step: StepView): string {
  const parts: string[] = [step.kind.replace('_', ' ')]
  if (step.kind === 'signal' && step.signal) parts.push(`signal: ${step.signal}`)
  if (step.kind === 'activity' && step.activity) parts.push(step.activity)
  if (step.attempt > 1) parts.push(`attempt ${step.attempt}`)
  return parts.join(' · ')
}
