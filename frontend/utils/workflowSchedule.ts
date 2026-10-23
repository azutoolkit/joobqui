import type { AttributeDef, OverlapPolicy, ScheduleOutcome, SchedulerStatus, WorkflowSchedule, WorkflowScheduleInput } from '~/types/workflowFeatures'
import { toAttributeValue, validateValue, parseTime } from '~/utils/attributes'

const SECOND = 1000
const MINUTE = 60 * SECOND
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR
export const MIN_INTERVAL_MS = SECOND
export const MAX_INTERVAL_MS = 366 * DAY
export const SCHEDULE_ID = /^[A-Za-z0-9_-]{1,64}$/

export type IntervalUnit = 'seconds' | 'minutes' | 'hours' | 'days'
export const UNIT_MS: Record<IntervalUnit, number> = { seconds: SECOND, minutes: MINUTE, hours: HOUR, days: DAY }

export const OVERLAP: Record<OverlapPolicy, { label: string; help: string }> = {
  skip: { label: 'Skip', help: 'A due run is dropped while the previous one is still open.' },
  buffer_one: { label: 'Buffer one', help: 'One due run waits for the open one to finish; further ones are dropped.' },
  allow_all: { label: 'Allow all', help: 'Every due run starts, even while others are open.' },
  cancel_previous: { label: 'Cancel previous', help: 'The open run is cancelled and the new one starts.' },
}
export const OVERLAP_POLICIES = Object.keys(OVERLAP) as OverlapPolicy[]

export const OUTCOME: Record<ScheduleOutcome, { label: string; tone: 'success' | 'warning' | 'danger' | 'muted' | 'active' }> = {
  started: { label: 'Started', tone: 'success' },
  triggered: { label: 'Triggered', tone: 'success' },
  skipped: { label: 'Skipped', tone: 'warning' },
  buffered: { label: 'Buffered', tone: 'active' },
  missed: { label: 'Missed', tone: 'danger' },
}

/** 90000 -> "90 seconds"; the largest unit that divides it evenly. */
export function intervalParts(ms: number): { value: number; unit: IntervalUnit } {
  for (const unit of ['days', 'hours', 'minutes', 'seconds'] as const) if (ms % UNIT_MS[unit] === 0 && ms >= UNIT_MS[unit]) return { value: ms / UNIT_MS[unit], unit }
  return { value: ms / SECOND, unit: 'seconds' }
}

export function formatInterval(ms: number): string {
  const { value, unit } = intervalParts(ms)
  return value === 1 ? `every ${unit.slice(0, -1)}` : `every ${value} ${unit}`
}

/** "0 9 * * * · UTC" or "every 5 minutes". */
export const describeTiming = (s: Pick<WorkflowSchedule, 'cron' | 'interval_ms' | 'timezone'>): string =>
  s.cron ? `${s.cron} · ${s.timezone}` : s.interval_ms ? formatInterval(s.interval_ms) : '—'

/** Five fields, or an `@` macro such as `@daily`; the server checks the rest. */
export function validateCron(cron: string): string | null {
  const t = cron.trim()
  if (!t) return 'Enter a cron expression.'
  if (t.startsWith('@')) return /^@[a-z]+$/i.test(t) ? null : 'Use a macro such as @daily.'
  return t.split(/\s+/).length === 5 ? null : 'A cron expression has five fields: minute hour day month weekday.'
}

export function validTimezone(zone: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: zone })
    return zone.trim() !== ''
  } catch {
    return false
  }
}

export interface ScheduleForm {
  id: string
  workflow: string
  kind: 'cron' | 'interval'
  cron: string
  intervalValue: string
  intervalUnit: IntervalUnit
  timezone: string
  overlap: OverlapPolicy
  catchupSeconds: string
  jitterSeconds: string
  maxRuns: string
  startAt: string
  endAt: string
  paused: boolean
  inputText: string
  attributes: { name: string; value: string }[]
  note: string
  /** The stored input or attributes hold values the API hides (`[redacted]`, `[encrypted]`): they cannot be edited, and are left out of an update so they stay as they are. */
  inputLocked: boolean
  attributesLocked: boolean
}

/** Whether a JSON value holds a placeholder the API puts where it hides a value. */
export function hasHiddenValue(value: unknown): boolean {
  if (value === '[redacted]' || value === '[encrypted]') return true
  if (Array.isArray(value)) return value.some(hasHiddenValue)
  return typeof value === 'object' && value !== null && Object.values(value).some(hasHiddenValue)
}

export const blankForm = (): ScheduleForm => ({
  id: '', workflow: '', kind: 'cron', cron: '0 9 * * *', intervalValue: '15', intervalUnit: 'minutes', timezone: 'UTC', overlap: 'skip',
  catchupSeconds: '60', jitterSeconds: '0', maxRuns: '', startAt: '', endAt: '', paused: false, inputText: '{}', attributes: [], note: '', inputLocked: false, attributesLocked: false,
})

const isoOrEmpty = (ms: number | null) => (ms === null ? '' : new Date(ms).toISOString())

export function formFromSchedule(s: WorkflowSchedule): ScheduleForm {
  const interval = intervalParts(s.interval_ms ?? 15 * MINUTE)
  return {
    id: s.id, workflow: s.workflow, kind: s.cron ? 'cron' : 'interval', cron: s.cron ?? '0 9 * * *',
    intervalValue: String(interval.value), intervalUnit: interval.unit, timezone: s.timezone, overlap: s.overlap,
    catchupSeconds: String(Math.round(s.catchup_window_ms / SECOND)), jitterSeconds: String(Math.round(s.jitter_ms / SECOND)),
    maxRuns: s.max_runs === null ? '' : String(s.max_runs), startAt: isoOrEmpty(s.start_at), endAt: isoOrEmpty(s.end_at),
    paused: s.paused, inputText: hasHiddenValue(s.input) ? '' : JSON.stringify(s.input ?? null, null, 2),
    attributes: hasHiddenValue(s.search_attributes) ? [] : Object.entries(s.search_attributes ?? {}).map(([name, value]) => ({ name, value: String(value) })), note: s.note ?? '',
    inputLocked: hasHiddenValue(s.input), attributesLocked: hasHiddenValue(s.search_attributes),
  }
}

export type FormErrors = Partial<Record<'id' | 'workflow' | 'cron' | 'interval' | 'timezone' | 'catchup' | 'jitter' | 'maxRuns' | 'startAt' | 'endAt' | 'input' | 'attributes' | 'window', string>>

const wholeNumber = (t: string) => /^\d+$/.test(t.trim())

/** Checks the form the way the server will, so most mistakes show next to the field before a request is made. */
export function validateForm(f: ScheduleForm, mode: 'create' | 'edit', catalog: AttributeDef[] = []): FormErrors {
  const e: FormErrors = {}
  if (mode === 'create' && !SCHEDULE_ID.test(f.id)) e.id = 'Use 1 to 64 letters, digits, "_" or "-".'
  if (!f.workflow.trim()) e.workflow = 'Name the workflow to start.'
  if (f.kind === 'cron') {
    const c = validateCron(f.cron)
    if (c) e.cron = c
    if (!validTimezone(f.timezone)) e.timezone = 'Use an IANA zone such as UTC or Europe/Madrid.'
  } else {
    const ms = Number(f.intervalValue) * UNIT_MS[f.intervalUnit]
    if (!wholeNumber(f.intervalValue) || ms < MIN_INTERVAL_MS || ms > MAX_INTERVAL_MS) e.interval = 'From 1 second to 366 days.'
  }
  if (!wholeNumber(f.catchupSeconds)) e.catchup = 'Whole seconds, 0 or more.'
  if (!wholeNumber(f.jitterSeconds)) e.jitter = 'Whole seconds, 0 or more.'
  if (f.maxRuns.trim() !== '' && (!wholeNumber(f.maxRuns) || Number(f.maxRuns) < 1)) e.maxRuns = 'A positive whole number, or empty for no limit.'
  const start = f.startAt.trim() ? parseTime(f.startAt) : null
  const end = f.endAt.trim() ? parseTime(f.endAt) : null
  if (f.startAt.trim() && start === null) e.startAt = 'Use a date, a date and time, or RFC 3339.'
  if (f.endAt.trim() && end === null) e.endAt = 'Use a date, a date and time, or RFC 3339.'
  if (start !== null && end !== null && end <= start) e.window = 'The end must be after the start.'
  if (f.inputText.trim() && !f.inputLocked) {
    try {
      JSON.parse(f.inputText)
    } catch {
      e.input = 'Not valid JSON.'
    }
  }
  const seen = new Set<string>()
  for (const a of f.attributesLocked ? [] : f.attributes) {
    const def = catalog.find((d) => d.name === a.name)
    if (!a.name) e.attributes = 'Choose an attribute for every row.'
    else if (seen.has(a.name)) e.attributes = `"${a.name}" is listed twice.`
    else if (def?.system) e.attributes = `"${a.name}" is set by the engine.`
    else if (def) e.attributes = validateValue(def.type, a.value) ?? e.attributes
    seen.add(a.name)
  }
  return e
}

/**
 * The request body for the form. For an update every field is sent (a `null` clears the optional ones), so switching from cron to
 * an interval, or emptying the end date, takes effect.
 */
export function formToInput(f: ScheduleForm, mode: 'create' | 'edit', catalog: AttributeDef[] = []): WorkflowScheduleInput {
  const attrs: Record<string, string | number | boolean> = {}
  for (const a of f.attributes) {
    const def = catalog.find((d) => d.name === a.name)
    attrs[a.name] = def ? toAttributeValue(def.type, a.value) : a.value
  }
  const body: WorkflowScheduleInput = {
    workflow: f.workflow.trim(),
    cron: f.kind === 'cron' ? f.cron.trim() : null,
    interval_ms: f.kind === 'interval' ? Number(f.intervalValue) * UNIT_MS[f.intervalUnit] : null,
    overlap: f.overlap,
    catchup_window_ms: Number(f.catchupSeconds) * SECOND,
    jitter_ms: Number(f.jitterSeconds) * SECOND,
    max_runs: f.maxRuns.trim() === '' ? null : Number(f.maxRuns),
    start_at: f.startAt.trim() ? parseTime(f.startAt) : null,
    end_at: f.endAt.trim() ? parseTime(f.endAt) : null,
    input: f.inputText.trim() ? JSON.parse(f.inputText) : null,
    search_attributes: attrs,
    note: f.note.trim() === '' ? null : f.note.trim(),
  }
  // Hidden values are not ours to send back: leaving the field out keeps what is stored.
  if (mode === 'edit' && f.inputLocked) delete body.input
  if (mode === 'edit' && f.attributesLocked) delete body.search_attributes
  if (f.kind === 'cron') body.timezone = f.timezone.trim()
  if (mode === 'create') {
    body.id = f.id.trim()
    body.paused = f.paused
  }
  return body
}

/** What the banner above the list says about the process that fires schedules. */
export interface SchedulerBanner {
  tone: 'ok' | 'warning' | 'unknown'
  title: string
  detail: string
}

export function schedulerBanner(status: SchedulerStatus | null, activeSchedules: number): SchedulerBanner {
  if (!status) return { tone: 'unknown', title: 'Scheduler status unknown', detail: 'The console could not ask whether anything is firing schedules.' }
  if (status.leader_alive) {
    const where = status.in_process ? 'This API server runs the scheduler.' : 'A workflow worker runs the scheduler.'
    return { tone: 'ok', title: 'A scheduler is running', detail: `${where} Schedules fire on time.` }
  }
  return {
    tone: 'warning',
    title: 'No scheduler is running: schedules do not fire',
    detail: `${activeSchedules > 0 ? `${activeSchedules} active ${activeSchedules === 1 ? 'schedule waits' : 'schedules wait'} for one. ` : ''}Start a joobq-pro workflow Worker with its scheduler on, or run this server with JOOBQUI_WORKFLOW_SCHEDULER=true. Creating, pausing and editing schedules still works; nothing starts until a scheduler is alive.`,
  }
}

/** Backfill limits: the end may not be in the future, the range is at most 366 days (the server also caps the count at 1000). */
export function validateBackfill(fromText: string, toText: string, now: number): string | null {
  const from = parseTime(fromText)
  const to = parseTime(toText)
  if (from === null || to === null) return 'Give both ends as a date, a date and time, or RFC 3339.'
  if (to < from) return 'The end must not be before the start.'
  if (to > now) return 'The end may not be in the future.'
  if (to - from > MAX_INTERVAL_MS) return 'The range is at most 366 days.'
  return null
}

/** Words for how a schedule is doing. */
export function statusTone(s: Pick<WorkflowSchedule, 'status'>): 'success' | 'warning' | 'muted' {
  return s.status === 'active' ? 'success' : s.status === 'paused' ? 'warning' : 'muted'
}

/** A fire time in the schedule's own zone, with the zone's short name: "24 Oct 2026, 02:00 CEST". */
export function formatZoned(ms: number, zone: string): string {
  try {
    return new Intl.DateTimeFormat('en-GB', { timeZone: zone, day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZoneName: 'short' }).format(new Date(ms))
  } catch {
    return new Date(ms).toISOString()
  }
}
