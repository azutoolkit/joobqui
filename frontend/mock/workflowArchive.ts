import { ApiError, type Page, type Role } from '~/types/api'
import type { HistoryEvent, StepView, WorkflowDetail } from '~/types/workflow'
import type { ArchiveItem, ArchivedRun, ArchiveStatus, ReplayResult } from '~/types/workflowFeatures'

const MIN = 60_000
const COUNT = 137
const NAMES = ['etl-pipeline', 'order-fulfilment', 'ledger-close', 'user-onboarding', 'invoice-sync']

interface Entry {
  index: number
  id: string
  name: string
  archivedAt: number
  bytes: number
  redacted: boolean
  events: number
}

/** The mock's history archive: runs retention exported before it deleted them. A few are special so every state of the page can be seen. */
export class MockArchive {
  private readonly entries: Entry[]

  constructor(private readonly now: () => number) {
    const t = now()
    this.entries = Array.from({ length: COUNT }, (_, i) => {
      const name = NAMES[i % NAMES.length]!
      return {
        index: i,
        // One id has slashes in it, as the ids of runs started by a client may.
        id: i === 3 ? 'nightly/reconcile/2026-09-30' : `${name}-${(0x3a91c0 + i * 7919).toString(16)}`,
        name: i === 3 ? 'ledger-close' : name,
        archivedAt: t - (i * 41 + 12) * MIN,
        bytes: 3_000 + ((i * 977) % 40_000),
        redacted: i % 4 === 1,
        events: i === 0 ? 260 : 14 + (i % 4),
      }
    })
  }

  private find(id: string): Entry {
    const entry = this.entries.find((e) => e.id === id)
    if (!entry) throw new ApiError('not_found', `workflow "${id}" has no archived copy`, 404)
    return entry
  }

  status(): ArchiveStatus {
    const t = this.now()
    return {
      enabled: true, configured_here: true, configured_cluster: true, skipped_passes: 0, redacted: false, max_runs: 5000, max_bytes: 52_428_800, runs: this.entries.length, archived_total: this.entries.length + 1_284, failures: 2,
      recent_failures: [
        { id: 'etl-pipeline-8e21aa', message: 'the run is larger than the archive allows (64.2 MB over 50 MB)', at: t - 3 * 60 * MIN },
        { id: 'ledger-close-19c04f', message: 'could not write the file: no space left on device', at: t - 25 * MIN },
      ],
    }
  }

  list(cursor?: string, limit = 50): Page<ArchiveItem> {
    const start = cursor ? Number(cursor) : 0
    if (!Number.isInteger(start) || start < 0) throw new ApiError('invalid', 'cursor is not valid', 422)
    const end = start + limit
    return { items: this.entries.slice(start, end).map((e) => ({ id: e.index === 6 ? '?9f3a07c1' : e.id, archived_at: e.archivedAt, bytes: e.bytes, unreadable: e.index === 6 })), next_cursor: end < this.entries.length ? String(end) : null }
  }

  private eventsOf(e: Entry): HistoryEvent[] {
    const started = e.archivedAt - 6 * 60 * MIN
    const events: HistoryEvent[] = []
    const push = (type: HistoryEvent['type'], step_id: string | null, data: Record<string, unknown> | null, attempt: number | null = null) =>
      events.push({ seq: events.length + 1, ts: started + events.length * 4_000, type, step_id, attempt, data })
    push('workflow_started', null, { workflow_id: e.id, name: e.name, input: { customer: 'acme', api_token: '[redacted]' } })
    const steps = Math.floor((e.events - 2) / 3)
    for (let n = 1; n <= steps; n++) {
      const id = `step_${n}`
      // One event of one run carries more than the server will send, and says so.
      const big = e.index === 5 && n === 2
      push('step_scheduled', id, { activity: `Activity${n}`, input: big ? { $truncated: 524_288 } : { n } }, 1)
      push('step_started', id, null, 1)
      push('step_completed', id, { output: big ? { $truncated: 524_288 } : { n, ok: true } }, 1)
    }
    while (events.length < e.events - 1) push('signal_received', null, { name: 'ping' })
    push('workflow_completed', null, { output: { steps } })
    return events
  }

  private detailOf(e: Entry, events: HistoryEvent[]): WorkflowDetail {
    const steps: StepView[] = Array.from({ length: Math.min(6, Math.floor((e.events - 2) / 3)) }, (_, k) => ({
      id: `step_${k + 1}`, kind: 'activity', status: 'completed', depends_on: k ? [`step_${k}`] : [], attempt: 1, activity: `Activity${k + 1}`, signal: null, child_id: null, input: null,
      output: null, error: null, started_at: events[0]!.ts + k * 12_000, closed_at: events[0]!.ts + k * 12_000 + 8_000, compensated: false, max_attempts: 3,
    }))
    return {
      id: e.id, name: e.name, status: 'completed', started_at: events[0]!.ts, closed_at: events[events.length - 1]!.ts, def_hash: 'c0ffee12ab34', seq: events.length, parent_id: null,
      steps_total: steps.length, steps_done: steps.length, attributes: {}, run: 1, root_id: e.id, continued_from: null, continued_to: null, schedule: null, input: null, output: null,
      failure: null, cancel_requested: false, compensating: false, compensation_incomplete: false, steps, compensations: [], queries: [], updates: [], versions: {}, scopes: [], build: null, build_status: null,
    }
  }

  get(id: string, afterSeq = 0, limit = 200): ArchivedRun {
    const e = this.find(id)
    if (!Number.isInteger(limit) || limit < 1 || limit > 500) throw new ApiError('invalid', 'limit must be from 1 to 500', 422)
    const all = this.eventsOf(e)
    const rest = all.filter((x) => x.seq > afterSeq)
    const page = rest.slice(0, limit)
    const last = all[all.length - 1]!
    return {
      id: e.id, archived_at: e.archivedAt, redacted: e.redacted,
      summary: { name: e.name, def_hash: 'c0ffee12ab34', status: 'completed', run: 1, root_id: e.id, continued_from: null, continued_to: null, parent_id: null, started_at: all[0]!.ts, closed_at: last.ts, events: all.length },
      // One copy kept no final state at all.
      detail: e.index === 7 ? null : this.detailOf(e, all),
      events: page, events_total: all.length, next_after_seq: rest.length > limit ? page[page.length - 1]!.seq : null,
    }
  }

  replay(id: string, role: Role): ReplayResult {
    if (role === 'viewer') throw new ApiError('forbidden_role', 'This needs the operator role.', 403)
    const e = this.find(id)
    if (e.redacted) throw new ApiError('archive_redacted', 'The archived history was redacted, so it cannot be replayed', 409)
    const events = this.eventsOf(e)
    if (e.index !== 2) return { ok: true, events: events.length, status: 'completed', divergence: null }
    const recorded = events[3] ?? null
    return {
      ok: false, events: events.length, status: 'completed',
      divergence: {
        index: 3, seq: recorded?.seq ?? 4, kind: 'mismatch', reason: 'the history started step "step_1" here, but the definition registered now starts "step_1b"', recorded,
        expected: recorded ? { ...recorded, step_id: 'step_1b', data: { activity: 'Activity1b' } } : null,
      },
    }
  }
}
