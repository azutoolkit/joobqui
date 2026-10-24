import type { HistoryEvent } from '~/types/workflow'

export type SegmentKind = 'queued' | 'running' | 'waiting' | 'timer' | 'child' | 'backoff'
export type SegmentOutcome = 'completed' | 'failed' | 'timed_out' | 'aborted' | 'open'

export interface Segment {
  kind: SegmentKind
  attempt: number
  start: number
  /** null while still in progress; drawn up to "now". */
  end: number | null
  outcome: SegmentOutcome
}

export interface TimelineRow {
  stepId: string
  segments: Segment[]
  start: number
  end: number | null
}

export interface Timeline {
  rows: TimelineRow[]
  start: number
  end: number
}

const bySeq = (a: HistoryEvent, b: HistoryEvent) => a.seq - b.seq

/**
 * Turns the event history into one row per step with a bar per attempt:
 * queued (scheduled → started), running (started → closed), plus waiting
 * signals, timers and child workflows. Pure, so it also works for any point
 * of the time-travel scrubber.
 */
export function buildTimeline(events: HistoryEvent[], now: number): Timeline {
  const rows = new Map<string, Segment[]>()
  const open = new Map<string, Segment>() // step + attempt → segment still in progress
  const key = (id: string, attempt: number | null) => `${id}#${attempt ?? 1}`
  const segmentsOf = (id: string) => rows.get(id) ?? rows.set(id, []).get(id)!

  const begin = (id: string, attempt: number | null, kind: SegmentKind, ts: number) => {
    const segment: Segment = { kind, attempt: attempt ?? 1, start: ts, end: null, outcome: 'open' }
    segmentsOf(id).push(segment)
    open.set(key(id, attempt), segment)
  }
  const close = (id: string, attempt: number | null, ts: number, outcome: SegmentOutcome) => {
    const segment = open.get(key(id, attempt))
    if (!segment) return
    segment.end = ts
    segment.outcome = outcome
    open.delete(key(id, attempt))
  }
  const closeAll = (id: string, ts: number, outcome: SegmentOutcome) => {
    for (const [k, segment] of open) {
      if (!k.startsWith(`${id}#`)) continue
      segment.end = ts
      segment.outcome = outcome
      open.delete(k)
    }
  }
  const isWaiting = (id: string, attempt: number | null) => open.get(key(id, attempt))?.kind === 'waiting'

  let firstTs = Infinity
  let lastTs = -Infinity
  for (const e of [...events].sort(bySeq)) {
    firstTs = Math.min(firstTs, e.ts)
    lastTs = Math.max(lastTs, e.ts)
    const id = e.step_id
    switch (e.type) {
      case 'step_scheduled':
        if (id) {
          close(id, e.attempt, e.ts, 'completed') // a backoff for this attempt ends
          begin(id, e.attempt, e.data?.kind === 'signal' ? 'waiting' : 'queued', e.ts)
        }
        break
      case 'step_started':
        if (id) {
          close(id, e.attempt, e.ts, 'completed') // the queue wait ends
          begin(id, e.attempt, 'running', e.ts)
        }
        break
      case 'timer_started':
        if (id) begin(id, 1, 'timer', e.ts)
        break
      case 'timer_fired':
        if (typeof e.data?.timer_id === 'string') close(e.data.timer_id, 1, e.ts, 'completed')
        break
      case 'child_workflow_started':
        if (id) begin(id, e.attempt, 'child', e.ts)
        break
      case 'child_workflow_completed':
        if (id) close(id, e.attempt, e.ts, e.data?.status === 'completed' ? 'completed' : 'failed')
        break
      case 'step_completed':
        if (id) close(id, e.attempt, e.ts, 'completed')
        break
      case 'step_failed':
        if (id) close(id, e.attempt, e.ts, 'failed')
        break
      case 'step_timed_out':
        if (id) close(id, e.attempt, e.ts, 'timed_out')
        break
      case 'step_retrying':
        // The backoff before the next attempt; the next step_scheduled ends it.
        if (id) begin(id, e.data?.next_attempt as number ?? (e.attempt ?? 1) + 1, 'backoff', e.ts)
        break
      case 'step_skipped':
      case 'step_cancelled':
        if (id) closeAll(id, e.ts, 'aborted')
        break
      case 'workflow_completed':
      case 'workflow_failed':
      case 'workflow_terminated':
      case 'workflow_cancelled':
      case 'workflow_timed_out':
        // Whatever was still in flight stops with the workflow.
        for (const stepId of rows.keys()) closeAll(stepId, e.ts, 'aborted')
        break
      default:
        break
    }
    if (e.type === 'step_completed' && id && isWaiting(id, e.attempt)) close(id, e.attempt, e.ts, 'completed')
  }

  const list: TimelineRow[] = [...rows.entries()]
    .map(([stepId, all]) => [stepId, all.filter((s) => !(s.kind === 'backoff' && s.end === s.start))] as const)
    .filter(([, segments]) => segments.length > 0)
    .map(([stepId, segments]) => ({
      stepId,
      segments,
      start: segments[0]!.start,
      end: segments.some((s) => s.end === null) ? null : Math.max(...segments.map((s) => s.end!)),
    }))
    .sort((a, b) => a.start - b.start)

  const running = list.some((r) => r.end === null)
  const start = Number.isFinite(firstTs) ? firstTs : now
  const end = Math.max(running ? now : Number.isFinite(lastTs) ? lastTs : now, start + 1)
  return { rows: list, start, end }
}

/** Round tick positions (ms offsets from the start) for an axis of `span` ms. */
export function axisTicks(span: number, target = 6): number[] {
  const raw = span / target
  const steps = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 30_000, 60_000, 300_000, 600_000, 3_600_000]
  const step = steps.find((s) => s >= raw) ?? steps[steps.length - 1]!
  return Array.from({ length: Math.floor(span / step) + 1 }, (_, i) => i * step)
}
