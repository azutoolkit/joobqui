import { describe, expect, it } from 'vitest'
import { axisTicks, buildTimeline } from '~/utils/timeline'
import type { HistoryEvent, HistoryEventType } from '~/types/workflow'

let seq = 0
const ev = (type: HistoryEventType, ts: number, step_id: string | null, attempt: number | null = 1, data: Record<string, unknown> | null = null): HistoryEvent => ({ seq: ++seq, ts, type, step_id, attempt, data })

describe('buildTimeline', () => {
  it('splits an attempt into queue wait and run, and marks failures', () => {
    seq = 0
    const t = buildTimeline([
      ev('workflow_started', 0, null),
      ev('step_scheduled', 10, 'charge'), ev('step_started', 40, 'charge'), ev('step_failed', 90, 'charge'),
      ev('step_retrying', 90, 'charge'),
      ev('step_scheduled', 100, 'charge', 2), ev('step_started', 110, 'charge', 2), ev('step_completed', 160, 'charge', 2),
    ], 1000)
    const row = t.rows[0]!
    expect(row.segments.map((s) => [s.kind, s.attempt, s.outcome])).toEqual([
      ['queued', 1, 'completed'], ['running', 1, 'failed'], ['queued', 2, 'completed'], ['running', 2, 'completed'],
    ])
    expect(row.end).toBe(160)
    expect(t.end).toBe(160) // closed workflow: the axis stops at the last event, not at "now"
  })

  it('keeps open bars open and extends the axis to now', () => {
    seq = 0
    const t = buildTimeline([ev('step_scheduled', 0, 'a'), ev('step_started', 5, 'a')], 500)
    expect(t.rows[0]!.end).toBeNull()
    expect(t.rows[0]!.segments[1]).toMatchObject({ kind: 'running', end: null, outcome: 'open' })
    expect(t.end).toBe(500)
  })

  it('covers signals, timers, child workflows and orders rows by start', () => {
    seq = 0
    const t = buildTimeline([
      ev('step_scheduled', 0, 'approve', 1, { kind: 'signal' }), ev('step_completed', 300, 'approve'),
      ev('timer_started', 20, 'wait'), ev('timer_fired', 120, 'wait', null, { timer_id: 'wait' }),
      ev('child_workflow_started', 10, 'sub'), ev('child_workflow_completed', 200, 'sub', 1, { status: 'failed' }),
    ], 999)
    expect(t.rows.map((r) => r.stepId)).toEqual(['approve', 'sub', 'wait'])
    expect(t.rows[0]!.segments[0]).toMatchObject({ kind: 'waiting', outcome: 'completed', end: 300 })
    expect(t.rows[1]!.segments[0]).toMatchObject({ kind: 'child', outcome: 'failed' })
    expect(t.rows[2]!.segments[0]).toMatchObject({ kind: 'timer', end: 120 })
  })

  it('is empty-safe', () => {
    expect(buildTimeline([], 42)).toEqual({ rows: [], start: 42, end: 43 })
  })
})

describe('axisTicks', () => {
  it('picks round steps', () => {
    expect(axisTicks(1000, 5)).toEqual([0, 200, 400, 600, 800, 1000])
    expect(axisTicks(95, 6).slice(0, 3)).toEqual([0, 20, 40])
  })
})
