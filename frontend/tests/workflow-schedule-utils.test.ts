import { describe, expect, it } from 'vitest'
import { nextCronFires, nextIntervalFires, parseCron } from '~/mock/cron'
import type { SchedulerStatus, WorkflowSchedule } from '~/types/workflowFeatures'
import {
  blankForm, describeTiming, formatInterval, formFromSchedule, formToInput, formatZoned, intervalParts, schedulerBanner, validateBackfill, validateCron, validateForm, validTimezone,
} from '~/utils/workflowSchedule'

const NOW = Date.parse('2026-10-23T12:00:00Z')

const schedule = (over: Partial<WorkflowSchedule> = {}): WorkflowSchedule => ({
  id: 'nightly', workflow: 'etl', status: 'active', cron: '0 2 * * *', interval_ms: null, timezone: 'Europe/Madrid', overlap: 'skip', catchup_window_ms: 60_000, jitter_ms: 0,
  max_runs: null, start_at: null, end_at: null, paused: false, input: { full: true }, search_attributes: { customer: 'internal' }, note: null, created_at: 1, updated_at: 1,
  next_run: null, upcoming: [], last_run: null, last_started_at: null, last_workflow_id: null, last_outcome: null, running_workflow_id: null, runs: 0, skipped: 0, missed: 0,
  buffered: null, completed: false, ...over,
})

describe('timing', () => {
  it('reads and words intervals', () => {
    expect(intervalParts(90_000)).toEqual({ value: 90, unit: 'seconds' })
    expect(intervalParts(2 * 3_600_000)).toEqual({ value: 2, unit: 'hours' })
    expect(intervalParts(86_400_000)).toEqual({ value: 1, unit: 'days' })
    expect(formatInterval(300_000)).toBe('every 5 minutes')
    expect(formatInterval(3_600_000)).toBe('every hour')
    expect(describeTiming(schedule())).toBe('0 2 * * * · Europe/Madrid')
    expect(describeTiming(schedule({ cron: null, interval_ms: 900_000 }))).toBe('every 15 minutes')
  })

  it('checks cron and zone', () => {
    expect(validateCron('*/5 * * * *')).toBeNull()
    expect(validateCron('@daily')).toBeNull()
    expect(validateCron('* * *')).toMatch(/five fields/)
    expect(validateCron('')).toMatch(/Enter/)
    expect(validTimezone('Europe/Madrid')).toBe(true)
    expect(validTimezone('Mars/Olympus')).toBe(false)
  })

  it('shows a fire time in its own zone', () => {
    expect(formatZoned(Date.parse('2026-10-24T00:00:00Z'), 'Europe/Madrid')).toMatch(/24 Oct 2026, 02:00/)
    expect(formatZoned(Date.parse('2026-12-24T00:00:00Z'), 'UTC')).toMatch(/00:00/)
  })
})

describe('the schedule form', () => {
  it('is valid as it starts once named', () => {
    const f = { ...blankForm(), id: 'a', workflow: 'etl' }
    expect(validateForm(f, 'create')).toEqual({})
  })

  it('points at each mistake', () => {
    const e = validateForm(
      { ...blankForm(), id: 'bad id', workflow: ' ', cron: '1 2', timezone: 'Nowhere/Land', catchupSeconds: '-1', jitterSeconds: 'x', maxRuns: '0', startAt: 'soon', endAt: '2026-01-01', inputText: '{oops' },
      'create',
    )
    expect(Object.keys(e).sort()).toEqual(['catchup', 'cron', 'id', 'input', 'jitter', 'maxRuns', 'startAt', 'timezone', 'workflow'])
    expect(validateForm({ ...blankForm(), id: 'a', workflow: 'w', kind: 'interval', intervalValue: '0' }, 'create').interval).toBeDefined()
    expect(validateForm({ ...blankForm(), id: 'a', workflow: 'w', kind: 'interval', intervalValue: '400', intervalUnit: 'days' }, 'create').interval).toBeDefined()
    expect(validateForm({ ...blankForm(), id: 'a', workflow: 'w', startAt: '2026-02-01', endAt: '2026-01-01' }, 'create').window).toMatch(/after the start/)
    expect(validateForm({ ...blankForm(), workflow: 'w' }, 'edit').id).toBeUndefined() // the id is not edited
  })

  it('checks the attributes against the catalog', () => {
    const catalog = [
      { name: 'customer', type: 'keyword' as const, system: false, masked: false },
      { name: 'priority', type: 'int' as const, system: false, masked: false },
      { name: 'schedule_id', type: 'keyword' as const, system: true, masked: false },
    ]
    const base = { ...blankForm(), id: 'a', workflow: 'w' }
    expect(validateForm({ ...base, attributes: [{ name: 'priority', value: 'x' }] }, 'create', catalog).attributes).toMatch(/whole/)
    expect(validateForm({ ...base, attributes: [{ name: 'schedule_id', value: 'x' }] }, 'create', catalog).attributes).toMatch(/engine/)
    expect(validateForm({ ...base, attributes: [{ name: 'customer', value: 'a' }, { name: 'customer', value: 'b' }] }, 'create', catalog).attributes).toMatch(/twice/)
    expect(validateForm({ ...base, attributes: [{ name: 'customer', value: 'a' }] }, 'create', catalog)).toEqual({})
  })

  it('builds a create body with typed attributes and milliseconds', () => {
    const catalog = [{ name: 'priority', type: 'int' as const, system: false, masked: false }]
    const body = formToInput(
      { ...blankForm(), id: 'a', workflow: 'etl', timezone: 'Europe/Madrid', catchupSeconds: '30', jitterSeconds: '5', maxRuns: '10', startAt: '2026-12-01', paused: true, attributes: [{ name: 'priority', value: '3' }], inputText: '{"x":1}', note: ' hi ' },
      'create', catalog,
    )
    expect(body).toMatchObject({
      id: 'a', workflow: 'etl', cron: '0 9 * * *', interval_ms: null, timezone: 'Europe/Madrid', catchup_window_ms: 30_000, jitter_ms: 5000, max_runs: 10,
      start_at: Date.parse('2026-12-01T00:00:00Z'), end_at: null, paused: true, search_attributes: { priority: 3 }, input: { x: 1 }, note: 'hi', overlap: 'skip',
    })
  })

  it('switches an edited schedule from cron to an interval by clearing the cron', () => {
    const form = { ...formFromSchedule(schedule()), kind: 'interval' as const, intervalValue: '15', intervalUnit: 'minutes' as const, endAt: '' }
    const body = formToInput(form, 'edit')
    expect(body.cron).toBeNull()
    expect(body.interval_ms).toBe(900_000)
    expect(body.end_at).toBeNull()
    expect('id' in body).toBe(false)
    expect('paused' in body).toBe(false)
  })

  it('fills the form from a schedule', () => {
    const f = formFromSchedule(schedule({ cron: null, interval_ms: 7_200_000, max_runs: 4, start_at: NOW, jitter_ms: 5000 }))
    expect(f).toMatchObject({ kind: 'interval', intervalValue: '2', intervalUnit: 'hours', maxRuns: '4', jitterSeconds: '5', startAt: new Date(NOW).toISOString() })
    expect(f.attributes).toEqual([{ name: 'customer', value: 'internal' }])
    expect(JSON.parse(f.inputText)).toEqual({ full: true })
  })
})

describe('the scheduler banner', () => {
  const status = (over: Partial<SchedulerStatus> = {}): SchedulerStatus => ({ in_process: false, leader_alive: true, lease_ms_left: 10_000, ...over })

  it('is calm when a scheduler is alive', () => {
    expect(schedulerBanner(status(), 3)).toMatchObject({ tone: 'ok' })
    expect(schedulerBanner(status({ in_process: true }), 3).detail).toMatch(/This API server/)
  })

  it('says plainly that schedules do not fire when none is alive', () => {
    const b = schedulerBanner(status({ leader_alive: false, lease_ms_left: null }), 2)
    expect(b.tone).toBe('warning')
    expect(b.title).toMatch(/do not fire/)
    expect(b.detail).toMatch(/2 active schedules wait/)
    expect(b.detail).toMatch(/JOOBQUI_WORKFLOW_SCHEDULER=true/)
    expect(schedulerBanner(status({ leader_alive: false }), 0).detail).not.toMatch(/wait/)
  })

  it('admits not knowing', () => {
    expect(schedulerBanner(null, 1).tone).toBe('unknown')
  })
})

describe('backfill range', () => {
  it('refuses a future end, a backwards or oversized range, and unreadable times', () => {
    expect(validateBackfill('2026-10-01', '2026-10-07', NOW)).toBeNull()
    expect(validateBackfill('2026-10-01', '2026-11-30', NOW)).toMatch(/future/)
    expect(validateBackfill('2026-10-07', '2026-10-01', NOW)).toMatch(/before/)
    expect(validateBackfill('2024-01-01', '2026-10-01', NOW)).toMatch(/366/)
    expect(validateBackfill('x', '2026-10-01', NOW)).toMatch(/both ends/)
  })
})

describe('the mock cron evaluator', () => {
  it('finds daily fire times in the schedule’s zone, across a daylight saving change', () => {
    // Madrid is UTC+2 until 03:00 on 25 Oct 2026, then UTC+1: 02:00 local is 00:00Z before, 01:00Z after (the 25th itself is the ambiguous hour).
    const fires = nextCronFires('0 2 * * *', 'Europe/Madrid', Date.parse('2026-10-23T12:00:00Z'), 4)
    const iso = fires.map((t) => new Date(t).toISOString())
    expect(iso).toHaveLength(4)
    expect([iso[0], iso[2], iso[3]]).toEqual(['2026-10-24T00:00:00.000Z', '2026-10-26T01:00:00.000Z', '2026-10-27T01:00:00.000Z'])
  })

  it('reads steps, lists, names and macros', () => {
    expect(nextCronFires('*/20 9 * * mon', 'UTC', Date.parse('2026-10-23T12:00:00Z'), 3).map((t) => new Date(t).toISOString())).toEqual(['2026-10-26T09:00:00.000Z', '2026-10-26T09:20:00.000Z', '2026-10-26T09:40:00.000Z'])
    expect(nextCronFires('@hourly', 'UTC', NOW, 2)).toEqual([NOW + 3_600_000, NOW + 7_200_000])
    expect(() => parseCron('61 * * * *')).toThrow()
    expect(() => parseCron('* * *')).toThrow()
  })

  it('counts intervals from an anchor', () => {
    expect(nextIntervalFires(60_000, NOW - 30_000, NOW, 2)).toEqual([NOW + 30_000, NOW + 90_000])
  })
})

describe('editing a schedule sends only what changed', () => {
  it('never puts a placeholder in the form nor sends it back, whole value or inside text', () => {
    const cases = [
      { user: 'a', password: '[redacted]' },
      { url: 'postgres://u:[redacted]@h/db' },
      { cmd: 'run --token=[redacted] --fast' },
      { note: 'sealed jqe1 is [encrypted] here' },
      { '[redacted]': 1 },
      [{ nested: { deep: 'password=[redacted]' } }],
    ]
    for (const input of cases) {
      const s = schedule({ input, search_attributes: { customer: 'x', card_ref: 'card=[encrypted]' } })
      const form = formFromSchedule(s)
      expect(form).toMatchObject({ inputLocked: true, attributesLocked: true, inputText: '', attributes: [] })
      expect(validateForm(form, 'edit')).toEqual({})
      const body = formToInput({ ...form, cron: '0 3 * * *' }, 'edit', [], formFromSchedule(s))
      expect(body).toEqual({ cron: '0 3 * * *', interval_ms: null, timezone: 'Europe/Madrid' })
      expect(JSON.stringify(body)).not.toMatch(/redacted|encrypted/)
    }
  })

  it('an edit that changes nothing sends nothing', () => {
    const s = schedule({ input: { a: 1 }, catchup_window_ms: 1500, jitter_ms: 500, start_at: NOW + 7, interval_ms: null })
    expect(formToInput(formFromSchedule(s), 'edit', [], formFromSchedule(s))).toEqual({})
  })

  it('keeps millisecond precision: a sub-second jitter is neither rounded nor re-sent, and a changed one is exact', () => {
    const s = schedule({ jitter_ms: 500, catchup_window_ms: 61_250 })
    const form = formFromSchedule(s)
    expect(form).toMatchObject({ jitterSeconds: '0.5', catchupSeconds: '61.25' })
    expect(validateForm(form, 'edit')).toEqual({})
    const body = formToInput({ ...form, note: 'x' }, 'edit', [], formFromSchedule(s))
    expect(body).toEqual({ note: 'x' })
    expect(formToInput({ ...form, jitterSeconds: '1.5' }, 'edit', [], formFromSchedule(s))).toEqual({ jitter_ms: 1500 })
  })

  it('an interval that is not a whole number of seconds shows exactly and can be saved', () => {
    const s = schedule({ cron: null, interval_ms: 90_500 })
    const form = formFromSchedule(s)
    expect(form).toMatchObject({ kind: 'interval', intervalValue: '90.5', intervalUnit: 'seconds' })
    expect(validateForm(form, 'edit').interval).toBeUndefined()
    expect(formToInput({ ...form, note: 'n' }, 'edit', [], formFromSchedule(s))).toEqual({ note: 'n' })
    expect(formToInput({ ...form, intervalValue: '91.25' }, 'edit', [], formFromSchedule(s))).toEqual({ cron: null, interval_ms: 91_250 })
    expect(validateForm({ ...form, intervalValue: '0.0004' }, 'edit').interval).toBeDefined()
  })

  it('switching kinds sends both timing fields; emptying an optional field sends null', () => {
    const s = schedule({ end_at: NOW + 1000, max_runs: 3 })
    const form = formFromSchedule(s)
    expect(formToInput({ ...form, kind: 'interval', intervalValue: '5', intervalUnit: 'minutes' }, 'edit', [], form)).toEqual({ cron: null, interval_ms: 300_000 })
    expect(formToInput({ ...form, endAt: '', maxRuns: '' }, 'edit', [], form)).toEqual({ end_at: null, max_runs: null })
  })
})
