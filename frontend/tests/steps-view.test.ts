import { describe, expect, it } from 'vitest'
import type { HistoryEvent, StepView, WorkflowDetail } from '~/types/workflow'
import { deriveStateAt } from '~/utils/derive-state'
import { eventDetail, eventTone, eventTypeName, keysOf, stepDetail, stepDot } from '~/utils/stepsView'

const step = (id: string, kind: StepView['kind'], depends_on: string[] = [], extra: Partial<StepView> = {}): StepView => ({
  id, kind, status: 'pending', depends_on, attempt: 0, activity: kind === 'activity' ? 'Act' : null, signal: kind === 'signal' ? 'approve' : null,
  child_id: null, input: null, output: null, error: null, started_at: null, closed_at: null, compensated: false, max_attempts: 3, ...extra,
})
const base = (): WorkflowDetail => ({
  id: 'A-1042', name: 'order-fulfilment', status: 'running', started_at: 0, closed_at: null, def_hash: 'h', seq: 0, parent_id: null,
  steps_total: 3, steps_done: 0, input: null, output: null, failure: null, cancel_requested: false, cancel_trigger: 'cancel', compensating: false,
  compensation_incomplete: false, steps: [step('reserve_inventory', 'activity'), step('charge_card', 'activity', ['reserve_inventory']), step('manager_approval', 'signal', ['charge_card'])],
  compensations: [], queries: [],
})
let n = 0
const ev = (type: HistoryEvent['type'], step_id: string | null = null, data: Record<string, unknown> | null = null, attempt: number | null = null): HistoryEvent =>
  ({ seq: ++n, ts: 1000 * n, type, step_id, attempt, data })

n = 0
const history: HistoryEvent[] = [
  ev('workflow_started', null, { input: { order: 'A-1042', amount: 4999 } }),
  ev('step_scheduled', 'reserve_inventory', { kind: 'activity' }, 1),
  ev('step_started', 'reserve_inventory', null, 1),
  ev('step_completed', 'reserve_inventory', { output: { reservation: 'r-1' } }, 1),
  ev('step_scheduled', 'charge_card', { kind: 'activity' }, 1),
  ev('step_started', 'charge_card', null, 1),
  ev('step_failed', 'charge_card', { type: 'Timeout', message: 'payment gateway timed out', retryable: true }, 1),
  ev('step_retrying', 'charge_card', { next_attempt: 2, delay_ms: 1500 }, 1),
  ev('step_scheduled', 'charge_card', { kind: 'activity' }, 2),
  ev('step_started', 'charge_card', null, 2),
  ev('step_completed', 'charge_card', { output: { charge: 'ch-1' } }, 2),
  ev('step_scheduled', 'manager_approval', { kind: 'signal', signal: 'approve' }, 1),
]

describe('step states at a seq (time travel)', () => {
  const dots = (seq: number) => deriveStateAt(base(), history, seq).steps.map(stepDot)

  it('shows the run as of the scrubbed event', () => {
    expect(dots(0)).toEqual(['pending', 'pending', 'pending'])
    expect(dots(3)).toEqual(['current', 'pending', 'pending'])
    expect(dots(4)).toEqual(['done', 'pending', 'pending'])
    expect(dots(7)).toEqual(['done', 'failed', 'pending'])
    expect(dots(8)).toEqual(['done', 'current', 'pending'])
    expect(dots(Infinity)).toEqual(['done', 'done', 'current'])
  })

  it('describes each step with its kind, signal and attempt', () => {
    const live = deriveStateAt(base(), history, Infinity).steps
    expect(live.map(stepDetail)).toEqual(['activity · Act', 'activity · Act · attempt 2', 'signal · signal: approve'])
  })
})

describe('event history lines', () => {
  it('colours events by kind', () => {
    expect(['workflow_started', 'step_scheduled', 'step_completed'].map(eventTone)).toEqual(['success', 'success', 'success'])
    expect(eventTone('step_failed')).toBe('danger')
    expect(eventTone('workflow_failed')).toBe('danger')
    expect(eventTone('step_retrying')).toBe('warning')
    expect(eventTone('step_started')).toBe('active')
    expect(eventTone('search_attributes_upserted')).toBe('muted')
  })

  it('names events as the engine does and shows payload keys, never values', () => {
    expect(eventTypeName('step_completed')).toBe('StepCompleted')
    expect(history.map(eventDetail)).toEqual([
      'input {order, amount}', 'attempt 1', 'attempt 1', 'output {reservation}', 'attempt 1', 'attempt 1',
      'payment gateway timed out', 'backoff 1.5s · attempt 2 next', 'attempt 2', 'attempt 2', 'output {charge}', 'waits for signal approve',
    ])
    expect(history.map(eventDetail).join(' ')).not.toContain('4999')
    expect(keysOf({ api_token: '[redacted]' })).toBe('{api_token}')
  })
})
