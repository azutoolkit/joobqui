import { ApiError, type Page } from '~/types/api'
import type { AttributeValues } from '~/types/workflow'
import type {
  BackfillRequest, BackfillResult, OverlapPolicy, SchedulerStatus, TriggerResult, WorkflowSchedule, WorkflowScheduleInput,
} from '~/types/workflowFeatures'
import { parseTime } from '~/utils/attributes'
import { MAX_INTERVAL_MS, MIN_INTERVAL_MS, SCHEDULE_ID } from '~/utils/workflowSchedule'
import { isValidZone, nextCronFires, nextIntervalFires, parseCron } from './cron'
import type { MockWorkflowFeatures } from './workflowFeatures'

const HOUR = 3_600_000
const DAY = 24 * HOUR
const OVERLAPS: OverlapPolicy[] = ['skip', 'buffer_one', 'allow_all', 'cancel_previous']
const UPCOMING = 5
const MAX_BACKFILL = 1000

/** Workflow names the mock engine has a definition for. */
export const MOCK_WORKFLOWS = ['order-fulfilment', 'etl-pipeline', 'user-onboarding', 'ledger-close', 'invoice-sync', 'reprice-batch']

type Row = Omit<WorkflowSchedule, 'status' | 'next_run' | 'upcoming' | 'completed'>

/** In-memory workflow schedules for the mock backend. Fire times are computed, nothing fires by itself. */
export class MockWorkflowSchedules {
  private readonly rows = new Map<string, Row>()

  constructor(
    private readonly now: () => number,
    private readonly features: MockWorkflowFeatures,
    private readonly status: SchedulerStatus,
    private readonly catalog: () => { name: string; system: boolean }[],
  ) {
    this.seed(now())
  }

  scheduler(): SchedulerStatus {
    return this.status
  }

  list(): Page<WorkflowSchedule> {
    return { items: [...this.rows.values()].sort((a, b) => a.created_at - b.created_at).map((r) => this.view(r)), next_cursor: null }
  }

  get(id: string): WorkflowSchedule {
    return this.view(this.row(id))
  }

  create(input: WorkflowScheduleInput): WorkflowSchedule {
    const id = input.id ?? ''
    if (!SCHEDULE_ID.test(id)) throw new ApiError('invalid', 'schedule id must be 1-64 letters, digits, _ or -', 422)
    if (this.rows.has(id)) throw new ApiError('conflict', `schedule "${id}" already exists`, 409)
    if (this.rows.size >= 1000) throw new ApiError('invalid', 'at most 1000 schedules', 422)
    const at = this.now()
    const row: Row = {
      id, workflow: '', cron: null, interval_ms: null, timezone: 'UTC', overlap: 'skip', catchup_window_ms: 60_000, jitter_ms: 0, max_runs: null, start_at: null, end_at: null,
      paused: false, input: null, search_attributes: {}, note: null, created_at: at, updated_at: at, last_run: null, last_started_at: null, last_workflow_id: null,
      last_outcome: null, running_workflow_id: null, runs: 0, skipped: 0, missed: 0, buffered: null,
    }
    this.rows.set(id, this.apply(row, input, true))
    return this.view(this.rows.get(id)!)
  }

  update(id: string, input: WorkflowScheduleInput): WorkflowSchedule {
    const row = this.row(id)
    const next = this.apply({ ...row }, input, false)
    next.updated_at = this.now()
    this.rows.set(id, next)
    return this.view(next)
  }

  remove(id: string): void {
    this.row(id)
    this.rows.delete(id)
  }

  setPaused(id: string, paused: boolean): WorkflowSchedule {
    const row = this.row(id)
    row.paused = paused
    row.updated_at = this.now()
    return this.view(row)
  }

  trigger(id: string, overlap?: OverlapPolicy): TriggerResult {
    const row = this.row(id)
    if (row.paused || (row.max_runs !== null && row.runs >= row.max_runs)) throw new ApiError('conflict', `schedule "${id}" is ${row.paused ? 'paused' : 'completed'}: resume it first`, 409)
    const policy = overlap ?? row.overlap
    const at = this.now()
    if (row.running_workflow_id && policy === 'skip') {
      row.skipped++
      row.last_outcome = 'skipped'
      return { outcome: 'skipped', workflow_id: null }
    }
    if (row.running_workflow_id && policy === 'buffer_one') {
      row.buffered = at
      row.last_outcome = 'buffered'
      return { outcome: 'buffered', workflow_id: null }
    }
    const workflowId = this.features.addScheduledRun(id, row.workflow, at, row.search_attributes, 'manual')
    Object.assign(row, { runs: row.runs + 1, last_started_at: at, last_workflow_id: workflowId, last_outcome: 'triggered', updated_at: at })
    return { outcome: 'started', workflow_id: workflowId }
  }

  backfill(id: string, request: BackfillRequest): BackfillResult {
    const row = this.row(id)
    if (request.overlap === 'cancel_previous') throw new ApiError('invalid', 'a backfill may not cancel live runs: use skip, buffer_one or allow_all', 422)
    const from = typeof request.from === 'number' ? request.from : parseTime(String(request.from))
    const to = typeof request.to === 'number' ? request.to : parseTime(String(request.to))
    if (from === null || to === null) throw new ApiError('invalid', 'from and to must be times (epoch ms or RFC 3339)', 422)
    if (to > this.now()) throw new ApiError('invalid', '"to" may not be in the future', 422)
    if (to < from || to - from > MAX_INTERVAL_MS) throw new ApiError('invalid', 'the range must be at most 366 days and end after it starts', 422)
    const times = this.fires(row, from - 1, MAX_BACKFILL + 1).filter((t) => t <= to)
    if (times.length > MAX_BACKFILL) throw new ApiError('invalid', 'the range holds more than 1000 fire times', 422)
    const policy = request.overlap ?? 'allow_all'
    // With an open run, skip and buffer_one leave the fire times out (the mock does not queue them).
    const blocked = row.running_workflow_id !== null && (policy === 'skip' || policy === 'buffer_one')
    const todo = blocked ? [] : times
    const fresh = todo.filter((t) => !this.features.has(`sched-${id}-${t}`))
    const runs = fresh.map((t) => this.features.addScheduledRun(id, row.workflow, t, row.search_attributes, 'backfill'))
    row.runs += runs.length
    return { from, to, count: runs.length, runs, existing: todo.length - fresh.length, skipped: blocked ? times.length : 0 }
  }

  // ---------------------------------------------------------------------------------------------------------------

  private row(id: string): Row {
    const row = this.rows.get(id)
    if (!row) throw new ApiError('not_found', `schedule "${id}" does not exist`, 404)
    return row
  }

  /** Validates the input as the server does and merges it over the row (omitted keeps, null clears). */
  private apply(row: Row, input: WorkflowScheduleInput, creating: boolean): Row {
    const has = (k: keyof WorkflowScheduleInput) => k in input
    const out = { ...row }
    if (has('workflow') || creating) {
      if (!input.workflow || !MOCK_WORKFLOWS.includes(input.workflow)) throw new ApiError('invalid', `workflow "${input.workflow ?? ''}" is not registered`, 422)
      out.workflow = input.workflow
    }
    if (has('cron')) out.cron = input.cron ?? null
    if (has('interval_ms')) out.interval_ms = input.interval_ms ?? null
    if ((out.cron === null) === (out.interval_ms === null)) throw new ApiError('invalid', 'give exactly one of cron and interval_ms', 422)
    if (out.cron !== null) {
      try {
        parseCron(out.cron)
      } catch (e) {
        throw new ApiError('invalid', `cron: ${e instanceof Error ? e.message : 'unreadable'}`, 422)
      }
    }
    if (out.interval_ms !== null && (out.interval_ms < MIN_INTERVAL_MS || out.interval_ms > MAX_INTERVAL_MS)) throw new ApiError('invalid', 'interval_ms must be between 1000 and 31622400000', 422)
    if (has('timezone')) {
      if (!input.timezone || !isValidZone(input.timezone)) throw new ApiError('invalid', `unknown time zone "${input.timezone ?? ''}"`, 422)
      out.timezone = input.timezone
    }
    if (has('overlap')) {
      if (!input.overlap || !OVERLAPS.includes(input.overlap)) throw new ApiError('invalid', 'overlap must be skip, buffer_one, allow_all or cancel_previous', 422)
      out.overlap = input.overlap
    }
    if (has('catchup_window_ms')) out.catchup_window_ms = Math.max(0, Number(input.catchup_window_ms))
    if (has('jitter_ms')) out.jitter_ms = Math.max(0, Number(input.jitter_ms))
    if (has('max_runs')) {
      if (input.max_runs !== null && input.max_runs !== undefined && (!Number.isInteger(input.max_runs) || input.max_runs < 1)) throw new ApiError('invalid', 'max_runs must be a positive whole number', 422)
      out.max_runs = input.max_runs ?? null
    }
    for (const key of ['start_at', 'end_at'] as const) {
      if (!has(key)) continue
      const v = input[key]
      const ms = v === null || v === undefined ? null : typeof v === 'number' ? v : parseTime(v)
      if (v !== null && v !== undefined && ms === null) throw new ApiError('invalid', `${key} must be epoch ms or RFC 3339`, 422)
      out[key] = ms
    }
    if (has('paused') && input.paused !== undefined) out.paused = input.paused
    if (has('input')) out.input = input.input ?? null
    if (has('note')) out.note = input.note ?? null
    if (has('search_attributes')) {
      const known = this.catalog()
      const attrs: AttributeValues = {}
      for (const [name, value] of Object.entries(input.search_attributes ?? {})) {
        const def = known.find((d) => d.name === name)
        if (!def) throw new ApiError('invalid', `attribute "${name}" is not registered`, 422)
        if (def.system) throw new ApiError('invalid', `attribute "${name}" is set by the engine`, 422)
        attrs[name] = value
      }
      out.search_attributes = attrs
    }
    return out
  }

  private fires(r: Row, from: number, count: number): number[] {
    const startAt = r.start_at ?? r.created_at
    const base = Math.max(from, startAt - 1)
    const times = r.cron ? nextCronFires(r.cron, r.timezone, base, count) : nextIntervalFires(r.interval_ms!, startAt, base, count)
    return times.filter((t) => r.end_at === null || t <= r.end_at)
  }

  private view(r: Row): WorkflowSchedule {
    const completed = r.max_runs !== null && r.runs >= r.max_runs
    const status = completed ? 'completed' : r.paused ? 'paused' : 'active'
    const upcoming = status === 'active' ? this.fires(r, this.now(), UPCOMING) : []
    return { ...r, status, completed, upcoming, next_run: upcoming[0] ?? null }
  }

  private seed(now: number): void {
    const at = (daysAgo: number) => now - daysAgo * DAY
    const base = { overlap: 'skip' as OverlapPolicy, catchup_window_ms: 60_000, jitter_ms: 0, max_runs: null, start_at: null, end_at: null, paused: false, input: null, note: null, buffered: null, running_workflow_id: null, search_attributes: {} as AttributeValues }
    const hourAgo = (h: number) => Math.floor((now - h * HOUR) / HOUR) * HOUR
    const add = (row: Row) => this.rows.set(row.id, row)
    add({
      ...base, id: 'nightly-reconcile', workflow: 'etl-pipeline', cron: '0 2 * * *', interval_ms: null, timezone: 'Europe/Madrid', input: { full: false }, search_attributes: { customer: 'internal', region: 'eu' },
      note: 'Reconciles yesterday’s orders', created_at: at(40), updated_at: at(3), last_run: hourAgo(20), last_started_at: hourAgo(20), last_workflow_id: `sched-nightly-reconcile-${hourAgo(20)}`, last_outcome: 'started',
      runs: 39, skipped: 2, missed: 1,
    })
    add({
      ...base, id: 'refresh-prices', workflow: 'reprice-batch', cron: null, interval_ms: 15 * 60_000, timezone: 'UTC', overlap: 'buffer_one', jitter_ms: 20_000, catchup_window_ms: 300_000,
      search_attributes: { customer: 'globex' }, created_at: at(12), updated_at: at(12), last_run: hourAgo(0), last_started_at: hourAgo(0), last_workflow_id: 'reprice-batch-7f3a', last_outcome: 'buffered',
      running_workflow_id: 'reprice-batch-7f3a', buffered: hourAgo(0), runs: 1_130, skipped: 4, missed: 0,
    })
    add({
      ...base, id: 'weekly-report', workflow: 'invoice-sync', cron: '0 8 * * mon', interval_ms: null, timezone: 'America/New_York', paused: true, note: 'Paused during the audit',
      created_at: at(90), updated_at: at(2), last_run: at(9), last_started_at: at(9), last_workflow_id: 'sched-weekly-report-0', last_outcome: 'started', runs: 12, skipped: 0, missed: 3, overlap: 'allow_all',
    })
    add({
      ...base, id: 'launch-promo', workflow: 'user-onboarding', cron: '*/30 * * * *', interval_ms: null, timezone: 'UTC', max_runs: 10, end_at: at(1), start_at: at(3),
      created_at: at(4), updated_at: at(4), last_run: at(1), last_started_at: at(1), last_workflow_id: `sched-launch-promo-${at(1)}`, last_outcome: 'started', runs: 10, skipped: 0, missed: 0,
    })
  }
}
