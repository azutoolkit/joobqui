import { beforeEach, describe, expect, it } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createLiveDriver } from '~/services/api/liveDriver'
import { createMockDriver } from '~/services/api/mockDriver'
import { setApi } from '~/services/api/registry'
import type { Http } from '~/services/api/http'
import { useWorkflowAttributeStore } from '~/stores/useWorkflowAttributeStore'
import { useWorkflowScheduleStore } from '~/stores/useWorkflowScheduleStore'
import { useWorkflowStore } from '~/stores/useWorkflowStore'
import { ApiError, type Role } from '~/types/api'
import { deriveStateAt } from '~/utils/derive-state'
import { emptyCondition } from '~/utils/searchFilters'

let clock = 1_800_000_000_000
const install = (role: Role = 'admin', options: { scheduler?: 'alive' | 'down' } = {}) => {
  const driver = createMockDriver({ latencyMs: [0, 0], failureRate: 0, now: () => clock, role, ...options })
  setApi(driver)
  return driver
}
const fails = async (promise: Promise<unknown>) => {
  try {
    await promise
  } catch (e) {
    return e as ApiError
  }
  throw new Error('expected the call to fail')
}

beforeEach(() => {
  clock = 1_800_000_000_000
  setActivePinia(createPinia())
})

describe('live driver: the new routes', () => {
  const calls: { method: string; path: string; options?: { query?: Record<string, unknown>; body?: unknown } }[] = []
  const http = (async (method: string, path: string, options?: { query?: Record<string, unknown>; body?: unknown }) => {
    calls.push({ method, path, options })
    return {}
  }) as Http
  const api = createLiveDriver(http, () => ({}) as never)
  beforeEach(() => (calls.length = 0))
  const last = () => calls[calls.length - 1]!

  it('passes the attribute filters as repeated parameters', async () => {
    await api.workflows.list({ status: 'running', eq: ['customer:acme', 'urgent:true'], range: ['total:100..200'], limit: 10 })
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflows', options: { query: { status: 'running', eq: ['customer:acme', 'urgent:true'], range: ['total:100..200'], limit: 10 } } })
  })

  it('maps lifecycle calls to their routes, encoding ids', async () => {
    await api.workflows.upsertAttributes('a/b', { set: { priority: 2 }, remove: ['x'] })
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflows/a%2Fb/attributes', options: { body: { set: { priority: 2 }, remove: ['x'] } } })
    await api.workflows.runs('a--r2')
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflows/a--r2/runs' })
    await api.workflows.continueAsNew('a', { cursor: 5 })
    expect(last()).toMatchObject({ path: '/api/v1/workflows/a/continue-as-new', options: { body: { input: { cursor: 5 } } } })
    await api.workflows.continueAsNew('a')
    expect(last().options?.body).toEqual({})
    await api.workflows.replay('a')
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflows/a/replay' })
    await api.workflows.migrate('a', { dry_run: true })
    expect(last()).toMatchObject({ path: '/api/v1/workflows/a/migrate', options: { body: { dry_run: true } } })
    await api.workflows.update('a', 'set priority', { update_id: 'u1', input: { priority: 2 }, timeout_ms: 500 })
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflows/a/updates/set%20priority', options: { body: { update_id: 'u1', input: { priority: 2 }, timeout_ms: 500 } } })
    await api.workflows.updateStatus('a', 'u1')
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflows/a/updates/u1' })
  })

  it('maps attributes, schedules, scheduler and retention', async () => {
    await api.workflowAttributes.list()
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflow-attributes' })
    await api.workflowAttributes.register('tier', 'keyword')
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflow-attributes', options: { body: { name: 'tier', type: 'keyword' } } })
    await api.workflowSchedules.create({ id: 's', workflow: 'w', cron: '@daily' })
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflow-schedules', options: { body: { id: 's', workflow: 'w', cron: '@daily' } } })
    await api.workflowSchedules.update('s', { cron: null, interval_ms: 60_000 })
    expect(last()).toMatchObject({ method: 'PUT', path: '/api/v1/workflow-schedules/s', options: { body: { cron: null, interval_ms: 60_000 } } })
    await api.workflowSchedules.remove('s')
    expect(last()).toMatchObject({ method: 'DELETE', path: '/api/v1/workflow-schedules/s' })
    await api.workflowSchedules.pause('s')
    await api.workflowSchedules.resume('s')
    expect(calls.slice(-2).map((c) => c.path)).toEqual(['/api/v1/workflow-schedules/s/pause', '/api/v1/workflow-schedules/s/resume'])
    await api.workflowSchedules.trigger('s', 'allow_all')
    expect(last()).toMatchObject({ path: '/api/v1/workflow-schedules/s/trigger', options: { body: { overlap: 'allow_all' } } })
    await api.workflowSchedules.backfill('s', { from: '2026-10-01', to: '2026-10-02' })
    expect(last()).toMatchObject({ path: '/api/v1/workflow-schedules/s/backfill', options: { body: { from: '2026-10-01', to: '2026-10-02' } } })
    await api.workflowSchedules.scheduler()
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflow-scheduler' })
    await api.workflowRetention.get()
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflow-retention' })
  })
})

describe('mock driver: search attributes', () => {
  it('lists the registered names with their types, a masked and system ones included', async () => {
    const api = install()
    const { items, limits } = await api.workflowAttributes.list()
    expect(items.find((d) => d.name === 'total')).toMatchObject({ type: 'float', masked: false, system: false })
    expect(items.find((d) => d.name === 'api_token')?.masked).toBe(true)
    expect(items.find((d) => d.name === 'schedule_id')?.system).toBe(true)
    expect(limits.max_conditions).toBe(8)
  })

  it('filters by eq, prefix and range and reports matched', async () => {
    const api = install()
    const all = await api.workflows.list({ limit: 500 })
    const acme = await api.workflows.list({ eq: ['customer:acme'], limit: 500 })
    expect(acme.items.length).toBeGreaterThan(0)
    expect(acme.items.every((w) => w.attributes?.customer === 'acme')).toBe(true)
    expect(acme.matched).toBe(acme.items.length)
    expect(acme.truncated).toBe(false)
    expect(all.matched).toBeUndefined() // no attribute filter, no `matched`

    const prefixed = await api.workflows.list({ prefix: ['customer:acme'], limit: 500 })
    expect(prefixed.items.length).toBeGreaterThanOrEqual(acme.items.length) // acme and acme-eu
    expect(prefixed.items.every((w) => String(w.attributes?.customer).startsWith('acme'))).toBe(true)

    const cheap = await api.workflows.list({ range: ['total:..100'], eq: ['customer:acme'], limit: 500 })
    expect(cheap.items.every((w) => (w.attributes?.total as number) <= 100 && w.attributes?.customer === 'acme')).toBe(true)
    expect(cheap.items.length).toBeLessThanOrEqual(acme.items.length)
  })

  it('refuses what the server refuses: unknown or masked names, wrong operators, search together with filters', async () => {
    const api = install()
    expect((await fails(api.workflows.list({ eq: ['nope:1'] }))).status).toBe(422)
    expect((await fails(api.workflows.list({ eq: ['api_token:x'] }))).message).toMatch(/hidden/)
    expect((await fails(api.workflows.list({ prefix: ['total:1'] }))).status).toBe(422)
    expect((await fails(api.workflows.list({ range: ['customer:a..b'] }))).status).toBe(422)
    expect((await fails(api.workflows.list({ eq: ['customer:acme'], search: 'x' }))).message).toMatch(/cannot be combined/)
    expect((await fails(api.workflows.list({ eq: Array.from({ length: 9 }, () => 'customer:acme') }))).status).toBe(422)
  })

  it('registers a name once, the same type again being fine and another type a conflict', async () => {
    const api = install()
    const def = await api.workflowAttributes.register('customer_tier', 'keyword')
    expect(def).toMatchObject({ name: 'customer_tier', type: 'keyword', system: false })
    await expect(api.workflowAttributes.register('customer_tier', 'keyword')).resolves.toMatchObject({ type: 'keyword' })
    expect((await fails(api.workflowAttributes.register('customer_tier', 'int'))).status).toBe(409)
    expect((await fails(api.workflowAttributes.register('Bad-Name', 'int'))).status).toBe(422)
    expect((await api.workflowAttributes.list()).items.some((d) => d.name === 'customer_tier')).toBe(true)
  })

  it('upserts attributes of an open run and refuses a system name, a wrong type or an unregistered name', async () => {
    const api = install()
    const open = (await api.workflows.list({ status: 'running', limit: 5 })).items[0]!
    const result = await api.workflows.upsertAttributes(open.id, { set: { priority: 5, urgent: true }, remove: ['region'] })
    expect(result.id).toBe(open.id)
    expect(result.attributes).toMatchObject({ priority: 5, urgent: true })
    expect(result.attributes.region).toBeUndefined()
    expect((await api.workflows.get(open.id)).attributes).toMatchObject({ priority: 5 })
    expect((await fails(api.workflows.upsertAttributes(open.id, { set: { schedule_id: 'x' } }))).status).toBe(422)
    expect((await fails(api.workflows.upsertAttributes(open.id, { set: { priority: 'high' as never } }))).status).toBe(422)
    expect((await fails(api.workflows.upsertAttributes(open.id, { set: { ghost: 1 } }))).status).toBe(422)
    const closed = (await api.workflows.list({ status: 'completed', limit: 5 })).items[0]!
    expect((await fails(api.workflows.upsertAttributes(closed.id, { set: { priority: 1 } }))).status).toBe(409)
  })

  it('starts a run with attributes, refusing an unregistered name or a wrong type', async () => {
    const api = install()
    const started = await api.workflows.start({ name: 'user-onboarding', search_attributes: { customer: 'newco', priority: 4 } })
    expect(started.attributes).toMatchObject({ customer: 'newco', priority: 4 })
    expect((await api.workflows.get(started.id)).attributes).toMatchObject({ customer: 'newco' })
    expect((await api.workflows.list({ eq: ['customer:newco'] })).items.map((w) => w.id)).toEqual([started.id])
    expect((await fails(api.workflows.start({ name: 'user-onboarding', search_attributes: { ghost: 1 } }))).status).toBe(422)
    expect((await fails(api.workflows.start({ name: 'user-onboarding', search_attributes: { priority: 'x' as never } }))).status).toBe(422)
  })

  it('follows a continue-as-new to the open run and masks what the API masks', async () => {
    const api = install()
    const result = await api.workflows.upsertAttributes('invoice-sync', { set: { priority: 4 } })
    expect(result.id).toBe('invoice-sync--r3')
    const detail = await api.workflows.get('invoice-sync--r3')
    expect(detail.attributes).toMatchObject({ priority: 4, card_ref: '[encrypted]', api_token: '[redacted]' })
  })
})

describe('mock driver: runs, continue-as-new and 409s', () => {
  it('lists a chain from any of its runs, oldest first', async () => {
    const api = install()
    for (const id of ['invoice-sync', 'invoice-sync--r2', 'invoice-sync--r3']) {
      const { items, truncated } = await api.workflows.runs(id)
      expect(items.map((r) => [r.run, r.status, r.current])).toEqual([[1, 'continued_as_new', false], [2, 'continued_as_new', false], [3, 'running', true]])
      expect(truncated).toBe(false)
    }
    const r2 = await api.workflows.get('invoice-sync--r2')
    expect(r2).toMatchObject({ run: 2, root_id: 'invoice-sync', continued_from: 'invoice-sync', continued_to: 'invoice-sync--r3' })
  })

  it('filters on the continued_as_new status', async () => {
    const api = install()
    const { items } = await api.workflows.list({ status: 'continued_as_new' })
    expect(items.map((w) => w.id).sort()).toEqual(['invoice-sync', 'invoice-sync--r2'])
  })

  it('continues the open run as a new run that joins the chain', async () => {
    const api = install()
    const next = await api.workflows.continueAsNew('invoice-sync--r3', { cursor: 2000 })
    expect(next).toMatchObject({ id: 'invoice-sync--r4', run: 4, status: 'running', continued_from: 'invoice-sync--r3' })
    expect((await api.workflows.get('invoice-sync--r4')).input).toEqual({ cursor: 2000 })
    const old = await api.workflows.get('invoice-sync--r3')
    expect(old).toMatchObject({ status: 'continued_as_new', continued_to: 'invoice-sync--r4' })
    expect((await api.workflows.runs('invoice-sync')).items).toHaveLength(4)
    expect((await fails(api.workflows.continueAsNew('invoice-sync--r3'))).status).toBe(409)
  })

  it('refuses continue-as-new on a run with activities in flight', async () => {
    const api = install()
    const running = (await api.workflows.list({ status: 'running', limit: 50 })).items.find((w) => w.id !== 'invoice-sync--r3' && w.id !== 'reprice-batch-7f3a')!
    expect((await fails(api.workflows.continueAsNew(running.id))).message).toMatch(/activities running/)
  })

  it('sends terminate and cancel on a continued run to the chain’s open run, and refuses them once the whole chain has finished', async () => {
    const api = install()
    await api.workflows.cancel('invoice-sync--r2')
    expect((await api.workflows.get('invoice-sync--r3')).status).toBe('cancelled')
    expect((await api.workflows.get('invoice-sync--r2')).status).toBe('continued_as_new') // the run asked about is untouched
    for (const act of [() => api.workflows.terminate('invoice-sync'), () => api.workflows.cancel('invoice-sync--r2')]) expect((await fails(act())).status).toBe(409)
  })

  it('refuses re-drive of a continued run', async () => {
    const api = install()
    const e = await fails(api.workflows.redrive('invoice-sync--r2'))
    expect(e.status).toBe(409)
    expect(e.message).toMatch(/cannot be re-driven/)
  })

  it('a chain’s history folds to continued_as_new, with attributes, versions and updates from its events', async () => {
    const api = install()
    const detail = await api.workflows.get('invoice-sync')
    const events = await api.workflows.history('invoice-sync')
    expect(events.at(-1)?.type).toBe('workflow_continued_as_new')
    const folded = deriveStateAt(detail, events, Infinity)
    expect(folded).toMatchObject({ status: 'continued_as_new', continued_to: 'invoice-sync--r2' })
    expect(folded.closed_at).not.toBeNull()
    const before = deriveStateAt(detail, events, events.length - 1) // time travel to before it moved on
    expect(before).toMatchObject({ status: 'running', continued_to: null })

    const tailDetail = await api.workflows.get('invoice-sync--r3')
    const tail = deriveStateAt(tailDetail, await api.workflows.history('invoice-sync--r3'), 10_000)
    expect(tail.versions).toEqual({ 'tax-rules': 2 })
    expect(tail.updates?.map((u) => [u.id, u.status])).toEqual([['upd-1', 'completed'], ['upd-2', 'rejected'], ['upd-3', 'failed']])
    expect(tail.attributes).toMatchObject({ card_ref: '[encrypted]', priority: 3 })
  })
})

describe('mock driver: replay and migration', () => {
  it('replays a clean run as ok and a diverging one with index, reason, recorded and expected', async () => {
    const api = install()
    expect(await api.workflows.replay('invoice-sync--r3')).toMatchObject({ ok: true, divergence: null })
    const r = await api.workflows.replay('reprice-batch-7f3a')
    expect(r.ok).toBe(false)
    expect(r.divergence).toMatchObject({ index: 6, seq: 7, kind: 'mismatch' })
    expect(r.divergence?.reason).toMatch(/apply_discount/)
    expect(r.divergence?.recorded?.step_id).toBe('apply_discount')
    expect(r.divergence?.expected?.step_id).toBe('apply_tiered_discount')
  })

  it('dry-runs first, changing nothing, and migrates a clean run', async () => {
    const api = install()
    const dry = await api.workflows.migrate('invoice-sync--r3', { dry_run: true })
    expect(dry).toMatchObject({ migrated: false, from: 'a1b2c3d4e5f6', to: 'c0ffee12ab34' })
    expect(dry.replay.ok).toBe(true)
    expect((await api.workflows.get('invoice-sync--r3')).def_hash).toBe('a1b2c3d4e5f6')
    const done = await api.workflows.migrate('invoice-sync--r3', {})
    expect(done.migrated).toBe(true)
    expect((await api.workflows.get('invoice-sync--r3')).def_hash).toBe('c0ffee12ab34')
    expect(await api.workflows.migrate('invoice-sync--r3', {})).toMatchObject({ migrated: false, replay: { ok: true } }) // already current
  })

  it('refuses to migrate over a divergence, and lets only an admin force it', async () => {
    const operator = install('operator')
    const refused = await operator.workflows.migrate('reprice-batch-7f3a', {})
    expect(refused).toMatchObject({ migrated: false, replay: { ok: false } })
    const forbidden = await fails(operator.workflows.migrate('reprice-batch-7f3a', { force: true }))
    expect(forbidden.forbiddenRole).toBe(true)

    const admin = install('admin')
    expect(await admin.workflows.migrate('reprice-batch-7f3a', { dry_run: true })).toMatchObject({ migrated: false, replay: { ok: false } })
    const forced = await admin.workflows.migrate('reprice-batch-7f3a', { force: true })
    expect(forced).toMatchObject({ migrated: true, to: '5d2e8f0aa913' })
  })
})

describe('mock driver: updates', () => {
  it('completes an update with its result and records it on the run', async () => {
    const api = install()
    const o = await api.workflows.update('invoice-sync--r3', 'set_priority', { input: { priority: 2 }, update_id: 'u-ok' })
    expect(o).toMatchObject({ update_id: 'u-ok', status: 'completed', result: { priority: 2, previous: 3 } })
    const again = await api.workflows.update('invoice-sync--r3', 'set_priority', { input: { priority: 5 }, update_id: 'u-ok' })
    expect(again).toMatchObject({ status: 'completed', result: { priority: 2 } }) // idempotent: the first outcome, never run twice
    expect((await api.workflows.get('invoice-sync--r3')).updates?.find((u) => u.id === 'u-ok')?.status).toBe('completed')
  })

  it('rejects with a reason and the handler’s message, which is an outcome and not an error', async () => {
    const api = install()
    const o = await api.workflows.update('invoice-sync--r3', 'set_priority', { input: { priority: 9 }, update_id: 'u-bad' })
    expect(o).toMatchObject({ status: 'rejected', reason: 'validation_failed', message: 'priority must be a whole number from 1 to 5' })
    expect(await api.workflows.update('invoice-sync--r3', 'nope', { update_id: 'u-unknown' })).toMatchObject({ status: 'rejected', reason: 'unknown_update' })
    expect(await api.workflows.update('invoice-sync--r2', 'set_priority', { update_id: 'u-closed' })).toMatchObject({ status: 'rejected', reason: 'workflow_closed' })
  })

  it('reports a failed update with its error', async () => {
    const api = install()
    const o = await api.workflows.update('invoice-sync--r3', 'break_it', { update_id: 'u-fail' })
    expect(o).toMatchObject({ status: 'failed', error: { type: 'PaymentGatewayError' } })
  })

  it('answers accepted when the wait is short, then the outcome once the work is done', async () => {
    const api = install()
    const first = await api.workflows.update('invoice-sync--r3', 'slow_recalc', { update_id: 'u-slow', timeout_ms: 500 })
    expect(first.status).toBe('accepted')
    expect((await api.workflows.updateStatus('invoice-sync--r3', 'u-slow')).status).toBe('accepted')
    clock += 3300
    expect(await api.workflows.updateStatus('invoice-sync--r3', 'u-slow')).toMatchObject({ status: 'completed', result: { recalculated: 214 } })
    expect((await fails(api.workflows.updateStatus('invoice-sync--r3', 'never-sent'))).status).toBe(404)
    expect((await api.workflows.update('invoice-sync--r3', 'slow_recalc', { update_id: 'u-slow-2', timeout_ms: 5000 })).status).toBe('completed')
  })

  it('validates the id and the wait', async () => {
    const api = install()
    expect((await fails(api.workflows.update('invoice-sync--r3', 'set_priority', { update_id: 'bad id' }))).status).toBe(422)
    expect((await fails(api.workflows.update('invoice-sync--r3', 'set_priority', { timeout_ms: 5 }))).status).toBe(422)
  })
})

describe('mock driver: workflow schedules', () => {
  it('lists schedules with upcoming fire times, counters and the last outcome', async () => {
    const api = install()
    const { items } = await api.workflowSchedules.list()
    expect(items.map((s) => [s.id, s.status])).toEqual([['weekly-report', 'paused'], ['nightly-reconcile', 'active'], ['refresh-prices', 'active'], ['launch-promo', 'completed']]) // creation order
    const by = (id: string) => items.find((s) => s.id === id)!
    const nightly = by('nightly-reconcile')
    expect(nightly.upcoming).toHaveLength(5)
    expect(nightly.next_run).toBe(nightly.upcoming[0])
    expect(nightly.upcoming.every((t, i, a) => t > clock && (i === 0 || t > a[i - 1]!))).toBe(true)
    expect(by('weekly-report')).toMatchObject({ upcoming: [], next_run: null, paused: true })
    expect(by('launch-promo')).toMatchObject({ completed: true, runs: 10 })
    expect(by('refresh-prices')).toMatchObject({ last_outcome: 'buffered', running_workflow_id: 'reprice-batch-7f3a' })
  })

  it('reports whether a scheduler is alive', async () => {
    expect(await install('admin').workflowSchedules.scheduler()).toMatchObject({ leader_alive: true })
    expect(await install('admin', { scheduler: 'down' }).workflowSchedules.scheduler()).toMatchObject({ leader_alive: false, lease_ms_left: null })
  })

  it('creates, edits (switching kinds), pauses, resumes and deletes', async () => {
    const api = install()
    const made = await api.workflowSchedules.create({ id: 'hourly-sync', workflow: 'etl-pipeline', cron: '0 * * * *', timezone: 'UTC', search_attributes: { customer: 'acme' } })
    expect(made).toMatchObject({ id: 'hourly-sync', status: 'active', cron: '0 * * * *', overlap: 'skip' })
    expect(made.upcoming).toHaveLength(5)
    const edited = await api.workflowSchedules.update('hourly-sync', { cron: null, interval_ms: 600_000, overlap: 'buffer_one' })
    expect(edited).toMatchObject({ cron: null, interval_ms: 600_000, overlap: 'buffer_one', workflow: 'etl-pipeline' })
    expect((await api.workflowSchedules.pause('hourly-sync')).status).toBe('paused')
    expect((await api.workflowSchedules.resume('hourly-sync')).status).toBe('active')
    await api.workflowSchedules.remove('hourly-sync')
    expect((await fails(api.workflowSchedules.get('hourly-sync'))).status).toBe(404)
  })

  it('refuses what the server refuses', async () => {
    const api = install()
    expect((await fails(api.workflowSchedules.create({ id: 'nightly-reconcile', workflow: 'etl-pipeline', cron: '@daily' }))).status).toBe(409)
    expect((await fails(api.workflowSchedules.create({ id: 'bad id', workflow: 'etl-pipeline', cron: '@daily' }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'not-registered', cron: '@daily' }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'etl-pipeline', cron: 'nonsense' }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'etl-pipeline', cron: '@daily', interval_ms: 60_000 }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'etl-pipeline', cron: '@daily', timezone: 'Mars/Base' }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'etl-pipeline', interval_ms: 500 }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'etl-pipeline', cron: '@daily', search_attributes: { ghost: 1 } }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.create({ id: 'a', workflow: 'etl-pipeline', cron: '@daily', search_attributes: { schedule_id: 'x' } }))).status).toBe(422)
  })

  it('triggers obeying the overlap policy, and backfills a range of fire times', async () => {
    const api = install()
    expect(await api.workflowSchedules.trigger('refresh-prices')).toEqual({ outcome: 'buffered', workflow_id: null }) // its policy is buffer_one with a run open
    expect(await api.workflowSchedules.trigger('refresh-prices', 'skip')).toEqual({ outcome: 'skipped', workflow_id: null })
    const started = await api.workflowSchedules.trigger('nightly-reconcile')
    expect(started.outcome).toBe('started')
    expect(started.workflow_id).toMatch(/^sched-nightly-reconcile-/)
    expect((await api.workflows.get(started.workflow_id!)).schedule).toMatchObject({ schedule_id: 'nightly-reconcile', trigger: 'manual' })

    const from = clock - 3 * 86_400_000
    const filled = await api.workflowSchedules.backfill('nightly-reconcile', { from, to: clock })
    expect(filled.count).toBeGreaterThanOrEqual(2)
    expect(filled.runs).toHaveLength(filled.count)
    expect(filled).toMatchObject({ existing: 0, skipped: 0 })
    expect(await api.workflowSchedules.backfill('nightly-reconcile', { from, to: clock })).toMatchObject({ count: 0, existing: filled.count }) // run again: nothing new
    expect((await fails(api.workflowSchedules.backfill('nightly-reconcile', { from, to: clock, overlap: 'cancel_previous' }))).status).toBe(422)
    expect(await api.workflowSchedules.backfill('refresh-prices', { from: clock - 3_600_000, to: clock, overlap: 'skip' })).toMatchObject({ count: 0, skipped: 5 }) // a run is open
    expect((await fails(api.workflowSchedules.trigger('weekly-report'))).status).toBe(409) // paused
    expect((await fails(api.workflowSchedules.trigger('launch-promo'))).status).toBe(409) // completed
    expect((await fails(api.workflowSchedules.backfill('nightly-reconcile', { from, to: clock + 86_400_000 }))).status).toBe(422)
    expect((await fails(api.workflowSchedules.backfill('refresh-prices', { from: clock - 300 * 86_400_000, to: clock }))).message).toMatch(/1000/) // a 15-minute interval holds more than 1000 fire times
  })

  it('finds the runs of a schedule through the eq filter on schedule_id', async () => {
    const api = install()
    const { items, matched } = await api.workflows.list({ eq: ['schedule_id:nightly-reconcile'] })
    expect(matched).toBe(3)
    expect(items.every((w) => w.schedule?.schedule_id === 'nightly-reconcile' && w.attributes?.schedule_id === 'nightly-reconcile')).toBe(true)
  })

  it('reads the retention policy', async () => {
    const r = await install().workflowRetention.get()
    expect(r).toMatchObject({ enabled: true, days: 30 })
    expect(r.last_run?.removed).toBeGreaterThan(0)
  })
})

describe('stores', () => {
  it('the attribute store loads once, shares a load in flight and adds a registered name', async () => {
    install()
    const store = useWorkflowAttributeStore()
    await Promise.all([store.load(), store.load()])
    expect(store.loaded).toBe(true)
    expect(store.searchable.some((d) => d.name === 'api_token')).toBe(false) // masked names cannot be searched
    expect(store.writable.some((d) => d.name === 'schedule_id')).toBe(false) // system names cannot be written
    expect(store.byName('total')?.type).toBe('float')
    await store.register('customer_tier', 'keyword')
    expect(store.byName('customer_tier')).toBeDefined()
    await store.loadRetention()
    expect(store.retention?.enabled).toBe(true)
  })

  it('the workflow store sends the valid conditions and keeps matched and truncated for the notice', async () => {
    install()
    await useWorkflowAttributeStore().load()
    const store = useWorkflowStore()
    store.filters.conditions = [{ ...emptyCondition('customer'), value: 'acme' }, { ...emptyCondition('priority'), value: 'not a number' }]
    store.filters.search = 'ignored while attributes filter'
    await store.loadList(true)
    expect(store.error).toBeNull()
    expect(store.items.length).toBeGreaterThan(0)
    expect(store.items.every((w) => w.attributes?.customer === 'acme')).toBe(true)
    expect(store.matched).toBe(store.items.length)
    expect(store.truncated).toBe(false)

    store.filters.conditions = []
    store.filters.search = ''
    await store.loadList(true)
    expect(store.matched).toBeNull()
  })

  it('the workflow store loads the chain with the run and upserts through the API', async () => {
    install()
    const store = useWorkflowStore()
    await store.open('invoice-sync--r2')
    expect(store.chain?.items).toHaveLength(3)
    expect(store.view).toMatchObject({ status: 'continued_as_new', run: 2 })
    expect(store.isOpen).toBe(false)
    const changed = await store.upsertAttributes('invoice-sync--r2', { set: { urgent: false } })
    expect(changed.id).toBe('invoice-sync--r3')
    store.close()
    expect(store.chain).toBeNull()
  })

  it('the schedule store loads schedules with the scheduler, and survives a scheduler it cannot read', async () => {
    install()
    const store = useWorkflowScheduleStore()
    await store.load()
    expect(store.list).toHaveLength(4)
    expect(store.activeCount).toBe(2)
    expect(store.pausedCount).toBe(1)
    expect(store.scheduler?.leader_alive).toBe(true)

    const driver = install()
    driver.workflowSchedules.scheduler = () => Promise.reject(new Error('down'))
    const again = useWorkflowScheduleStore()
    await again.load()
    expect(again.scheduler).toBeNull()
    expect(again.list).toHaveLength(4)
    expect(again.error).toBeNull()
  })

  it('the schedule store updates rows as the server confirms and drops a deleted one', async () => {
    install()
    const store = useWorkflowScheduleStore()
    await store.load()
    await store.setPaused('nightly-reconcile', true)
    expect(store.list.find((s) => s.id === 'nightly-reconcile')?.status).toBe('paused')
    await store.setPaused('nightly-reconcile', false)
    expect(store.list.find((s) => s.id === 'nightly-reconcile')?.status).toBe('active')
    const before = store.list.find((s) => s.id === 'nightly-reconcile')!.runs
    const result = await store.trigger('nightly-reconcile')
    expect(result.outcome).toBe('started')
    expect(store.list.find((s) => s.id === 'nightly-reconcile')?.runs).toBe(before + 1)
    const created = await store.create({ id: 'x1', workflow: 'etl-pipeline', interval_ms: 60_000 })
    expect(store.list.map((s) => s.id)).toContain(created.id)
    await store.remove('x1')
    expect(store.list.map((s) => s.id)).not.toContain('x1')
    expect(store.busy.size).toBe(0)
    const e = await fails(store.setPaused('ghost', true))
    expect(e.status).toBe(404)
    expect(store.busy.size).toBe(0) // released after a failure too
  })
})
