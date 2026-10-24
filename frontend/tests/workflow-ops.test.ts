import { beforeEach, describe, expect, it } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createLiveDriver } from '~/services/api/liveDriver'
import { createMockDriver } from '~/services/api/mockDriver'
import { setApi } from '~/services/api/registry'
import type { Http } from '~/services/api/http'
import { useWorkflowArchiveStore } from '~/stores/useWorkflowArchiveStore'
import { useWorkflowBuildStore } from '~/stores/useWorkflowBuildStore'
import { useWorkflowStore } from '~/stores/useWorkflowStore'
import { ApiError, featureOn, ALL_FEATURES_ON, type Capabilities, type Role } from '~/types/api'
import type { HistoryEvent, WorkflowScope } from '~/types/workflow'
import { deriveStateAt } from '~/utils/derive-state'
import { buildTimeline } from '~/utils/timeline'
import {
  archiveReplayFailure, buildInUse, eventLabel, eventNote, foldRepin, forceCannotOverride, inUseText, maskReason, pinSummary, repinCanContinue, repinText, scopeCancelBlock,
  scopeCancelFailure, setHealth, showTruncated, truncatedSize, validateReason,
} from '~/utils/workflowOps'

let clock = 1_800_000_000_000
const install = (role: Role = 'admin') => {
  const driver = createMockDriver({ latencyMs: [0, 0], failureRate: 0, now: () => clock, role })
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

describe('live driver: builds, scopes, archive', () => {
  const calls: { method: string; path: string; options?: { query?: Record<string, unknown>; body?: unknown } }[] = []
  const http = (async (method: string, path: string, options?: { query?: Record<string, unknown>; body?: unknown }) => {
    calls.push({ method, path, options })
    return {}
  }) as Http
  const api = createLiveDriver(http, () => ({}) as never)
  beforeEach(() => (calls.length = 0))
  const last = () => calls[calls.length - 1]!

  it('maps the build routes, encoding ids', async () => {
    await api.workflowBuilds.list('invoice-sync')
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflow-builds', options: { query: { workflow: 'invoice-sync' } } })
    await api.workflowBuilds.promote('2026/10.a', '*')
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflow-builds/2026%2F10.a/promote', options: { body: { workflow: '*' } } })
    await api.workflowBuilds.retire('b1', true)
    expect(last()).toMatchObject({ path: '/api/v1/workflow-builds/b1/retire', options: { body: { force: true } } })
    await api.workflowBuilds.retire('b1')
    expect(last().options?.body).toEqual({})
    await api.workflowBuilds.repin('b1', { to: 'b2', limit: 50 })
    expect(last()).toMatchObject({ path: '/api/v1/workflow-builds/b1/repin', options: { body: { to: 'b2', limit: 50 } } })
    await api.workflows.repin('a/b', { build: 'b2', cascade: true })
    expect(last()).toMatchObject({ path: '/api/v1/workflows/a%2Fb/repin', options: { body: { build: 'b2', cascade: true } } })
  })

  it('maps scope cancel and the build filter', async () => {
    await api.workflows.cancelScope('run/1', 'check out', 'because')
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflows/run%2F1/scopes/check%20out/cancel', options: { body: { reason: 'because' } } })
    await api.workflows.cancelScope('r', 's')
    expect(last().options?.body).toEqual({})
    await api.workflows.list({ build: 's-1' })
    expect(last().options?.query).toMatchObject({ build: 's-1' })
  })

  it('maps the archive routes, with a slash in the run id', async () => {
    await api.workflowArchive.list('50', 50)
    expect(last()).toMatchObject({ method: 'GET', path: '/api/v1/workflow-archive', options: { query: { cursor: '50', limit: 50 } } })
    await api.workflowArchive.get('nightly/reconcile/1', 200, 100)
    expect(last()).toMatchObject({ path: '/api/v1/workflow-archive/nightly%2Freconcile%2F1', options: { query: { after_seq: 200, limit: 100 } } })
    await api.workflowArchive.replay('nightly/reconcile/1')
    expect(last()).toMatchObject({ method: 'POST', path: '/api/v1/workflow-archive/nightly%2Freconcile%2F1/replay' })
  })
})

describe('capabilities', () => {
  it('treats the new flags as off when a server does not send them', () => {
    const caps = { api_version: 1, versions: {}, features: { ...ALL_FEATURES_ON, workflow_build_ids: undefined, workflow_scopes: undefined, workflow_archive: undefined }, limits: { max_page: 1, max_payload_bytes: 1 } } as unknown as Capabilities
    expect(featureOn(caps, 'workflow_build_ids')).toBe(false)
    expect(featureOn(caps, 'workflow_scopes')).toBe(false)
    expect(featureOn(caps, 'workflow_archive')).toBe(false)
    expect(featureOn(null, 'workflow_archive')).toBe(true)
  })
})

describe('pure logic', () => {
  it('summarises a pin', () => {
    expect(pinSummary(null, null, true).title).toBe('Not pinned')
    const waiting = pinSummary({ set: 's1', id: 'b1' }, { workers: 0, backlog: 3, waiting: true }, true)
    expect(waiting.waiting).toBe(true)
    expect(waiting.detail).toContain('Waiting for a worker of build b1')
    expect(waiting.detail).toContain('3 activities are queued')
    expect(pinSummary({ set: 's1', id: 'b1' }, { workers: 2, backlog: 0, waiting: false }, true).waiting).toBe(false)
  })

  it('judges a set', () => {
    const set = { set: 's', builds: ['b'], default_for: [], current: false, pinned: 0, workers: 0, backlog: 0, stalled: false }
    expect(setHealth({ ...set, stalled: true, pinned: 2, backlog: 1 }, true)).toBe('stalled')
    expect(setHealth(set, false)).toBe('drained')
    expect(setHealth({ ...set, workers: 2 }, false)).toBe('ready') // a fresh deploy nobody promoted yet
    expect(setHealth(set, true)).toBe('idle')
    expect(setHealth({ ...set, default_for: ['*'] }, false)).toBe('idle')
    expect(setHealth({ ...set, workers: 1, pinned: 1 }, true)).toBe('active')
  })

  it('reads build_in_use and explains it, and force does not beat a default', () => {
    const e = new ApiError('build_in_use', 'x', 409, { pinned: 4, workflow: 'invoice-sync' })
    const use = buildInUse(e)!
    expect(use).toEqual({ pinned: 4, workflow: 'invoice-sync' })
    expect(inUseText('b1', use)).toContain('4 open runs are pinned')
    expect(forceCannotOverride(use)).toBe(true)
    expect(forceCannotOverride({ pinned: 4, workflow: null })).toBe(false)
    expect(buildInUse(new ApiError('conflict', 'x', 409))).toBeNull()
  })

  it('keeps a bulk re-pin going only while the last call moved something', () => {
    let p = foldRepin(null, { from: 'b', to: null, moved: 100, skipped: 0, remaining: 130 })
    expect(repinCanContinue(p)).toBe(true)
    p = foldRepin(p, { from: 'b', to: null, moved: 100, skipped: 0, remaining: 30 })
    expect(p.moved).toBe(200)
    p = foldRepin(p, { from: 'b', to: null, moved: 0, skipped: 30, remaining: 30 })
    expect(repinCanContinue(p)).toBe(false)
    expect(repinText(p)).toContain('30 stay pinned')
    const done = foldRepin(null, { from: 'b', to: 'c', moved: 3, skipped: 0, remaining: 0 })
    expect(repinCanContinue(done)).toBe(false)
    expect(repinText(done)).toContain('workers can be stopped')
    // another target starts the count again
    expect(foldRepin(p, { from: 'b', to: 'c', moved: 1, skipped: 0, remaining: 9 }).moved).toBe(1)
  })

  it('decides when a scope may be cancelled', () => {
    const scope: WorkflowScope = { id: 'a', non_cancellable: false, timeout_ms: null, status: 'running', steps: [], started_at: 1, closed_at: null, cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null }
    const run = { open: true, cancelRequested: false, live: true }
    expect(scopeCancelBlock(scope, run, true)).toBeNull()
    expect(scopeCancelBlock(scope, run, false)).toBe('Needs the operator role')
    expect(scopeCancelBlock({ ...scope, non_cancellable: true }, run, true)).toContain('Non-cancellable')
    expect(scopeCancelBlock({ ...scope, status: 'cancelled' }, run, true)).toContain('nothing to cancel')
    expect(scopeCancelBlock({ ...scope, status: 'cancelling' }, run, true)).toContain('already being cancelled')
    expect(scopeCancelBlock(scope, { ...run, open: false }, true)).toContain('finished')
    expect(scopeCancelBlock(scope, { ...run, live: false }, true)).toContain('past')
    expect(validateReason('x'.repeat(501))).toContain('500')
    expect(validateReason('x'.repeat(500))).toBeNull()
    expect(validateReason('😀'.repeat(500))).toBeNull() // characters, not UTF-16 units
    expect(validateReason('😀'.repeat(501))).toContain('501 given')
  })

  it('words the scope cancel failures', () => {
    expect(scopeCancelFailure(new ApiError('not_found', 'x', 404)).refresh).toBe(true)
    expect(scopeCancelFailure(new ApiError('conflict', 'x', 409)).title).toBe('Nothing to cancel')
    expect(scopeCancelFailure(new ApiError('scope_not_cancellable', 'x', 422)).refresh).toBe(false)
  })

  it('masks obvious secrets in a reason preview', () => {
    expect(maskReason('customer left, api_key=abc123 and password: hunter2')).toBe('customer left, api_key=[redacted] and password=[redacted]')
  })

  it('labels the new events', () => {
    expect(eventLabel('scope_cancel_requested')).toBe('Scope cancel requested')
    expect(eventLabel('build_pinned')).toBe('Build pinned')
    expect(eventLabel('step_started')).toBe('Step Started')
    const ev = (type: HistoryEvent['type'], data: Record<string, unknown>): HistoryEvent => ({ seq: 1, ts: 0, type, step_id: null, attempt: null, data })
    expect(eventNote(ev('scope_cancel_requested', { scope_id: 'c', trigger: 'timeout', reason: null }))).toBe('scope c, timed out')
    expect(eventNote(ev('build_pinned', { build_set: 's2', build_id: 'b2', previous_set: 's1' }))).toContain('to build b2')
    expect(eventNote(ev('scope_cancelled', { scope_id: 'c', compensation_incomplete: true, failed_compensation: 'compensate:x' }))).toContain('compensate:x')
  })

  it('shows truncated values as too large', () => {
    expect(truncatedSize({ $truncated: 2048 })).toBe(2048)
    expect(truncatedSize({ $truncated: 1, other: 2 })).toBeNull()
    const r = showTruncated({ $truncated: 524_288 })
    expect(r.any).toBe(true)
    expect(showTruncated({ $truncated: 524_288 })).toEqual({ value: '[too large to show: 512 KB]', any: true })
    // only the marker that replaces a whole `data` is rewritten, never a value inside a payload
    const nested = { a: { $truncated: 524_288 }, c: 'x' }
    expect(showTruncated(nested)).toEqual({ value: nested, any: false })
    expect(showTruncated({ a: 1 }).any).toBe(false)
  })

  it('words archive replay failures', () => {
    expect(archiveReplayFailure(new ApiError('archive_redacted', 'x', 409)).title).toContain('cannot be replayed')
    expect(archiveReplayFailure(new ApiError('x', 'x', 503)).description).toContain('will not help')
  })
})

describe('time travel with scopes and pins', () => {
  it('folds scope events, cancelled steps and the pin', async () => {
    const api = install()
    const id = 'order-fulfilment-c4b7'
    const detail = await api.workflows.get(id)
    const events = await api.workflows.history(id, 0, 500)
    const live = deriveStateAt(detail, events, Infinity)
    expect(live.steps.find((s) => s.id === 'charge_card')?.status).toBe('cancelled')
    expect(live.steps_done).toBe(live.steps.length)
    const cancelAt = events.find((e) => e.type === 'scope_cancel_requested')!.seq
    const mid = deriveStateAt(detail, events, cancelAt)
    expect(mid.scopes?.find((s) => s.id === 'checkout')?.status).toBe('cancelling')
    expect(mid.steps.find((s) => s.id === 'charge_card')?.status).toBe('running')
    const done = deriveStateAt(detail, events, Number.MAX_SAFE_INTEGER - 1)
    expect(done.scopes?.map((s) => s.status)).toEqual(['cancelled', 'cancelled', 'completed'])
    expect(done.scopes?.find((s) => s.id === 'notify')?.failed_compensation).toBe('compensate:send_receipt')
    const pinned = await api.workflows.get('invoice-sync--r3')
    const pevents = await api.workflows.history('invoice-sync--r3', 0, 500)
    expect(deriveStateAt(pinned, pevents, 3).build).toBeNull()
    expect(deriveStateAt(pinned, pevents, Number.MAX_SAFE_INTEGER - 1).build).toEqual({ set: 's-2026-10', id: '2026-10-12.a' })
  })

  it('closes a timeline bar at a cancelled step', async () => {
    const api = install()
    const events = await api.workflows.history('order-fulfilment-c4b7', 0, 500)
    const row = buildTimeline(events, clock).rows.find((r) => r.stepId === 'charge_card')!
    expect(row.segments[row.segments.length - 1]!.outcome).toBe('aborted')
  })
})

describe('mock: builds', () => {
  it('lists sets with the current one first and a stalled one', async () => {
    const api = install()
    const { items } = await api.workflowBuilds.list('invoice-sync')
    expect(items[0]).toMatchObject({ set: 's-2026-10', current: true })
    const old = items.find((s) => s.set === 's-2026-09')!
    expect(old).toMatchObject({ stalled: true, workers: 0 })
    expect(old.pinned).toBeGreaterThan(200)
    expect(items.find((s) => s.set === 's-2026-10')!.builds).toEqual(['2026-10-12.a', '2026-10-19.b']) // oldest first, as the server lists them
    expect((await api.workflows.get('reprice-batch-7f3a')).build_status).toMatchObject({ waiting: true })
  })

  it('promotes (admin only) and refuses a bad workflow', async () => {
    const api = install()
    expect(await api.workflowBuilds.promote('2026-10-22.c', 'invoice-sync')).toEqual({ build: '2026-10-22.c', set: 's-2026-10c', workflow: 'invoice-sync' })
    expect((await api.workflowBuilds.list('invoice-sync')).items[0]!.set).toBe('s-2026-10c')
    expect((await fails(api.workflowBuilds.promote('nope', '*'))).status).toBe(404)
    expect((await fails(api.workflowBuilds.promote('2026-10-22.c', 'not-registered'))).status).toBe(422)
    const viewer = install('operator')
    expect((await fails(viewer.workflowBuilds.promote('2026-10-22.c', '*'))).forbiddenRole).toBe(true)
  })

  it('refuses to retire a build in use with counts, and force does not beat a default', async () => {
    const api = install()
    const e = await fails(api.workflowBuilds.retire('2026-09-30.a'))
    expect(e.code).toBe('build_in_use')
    expect(buildInUse(e)!.pinned).toBeGreaterThan(200)
    await api.workflowBuilds.retire('2026-09-30.a', true)
    expect((await api.workflowBuilds.list()).items.find((s) => s.set === 's-2026-09')?.builds).toEqual([])
    expect((await fails(api.workflowBuilds.retire(''))).status).toBe(404)
    await api.workflowBuilds.retire('2026-10-22.c') // not a default, nothing pinned: no conflict
    const def = await fails(api.workflowBuilds.retire('2026-10-12.a', true).then(() => api.workflowBuilds.retire('2026-10-19.b', true)))
    expect(def.code).toBe('build_in_use') // forced, but it is a workflow's default
  })

  it('re-pins in batches until a batch moves nothing', async () => {
    const api = install()
    let p = null as ReturnType<typeof foldRepin> | null
    for (let i = 0; i < 6 && (!p || repinCanContinue(p)); i++) p = foldRepin(p, await api.workflowBuilds.repin('2026-09-30.a', { limit: 100 }))
    expect(p!.remaining).toBe(0)
    expect(p!.moved).toBeGreaterThan(230)
    expect((await api.workflowBuilds.pinned()).items.find((s) => s.set === 's-2026-09')).toBeUndefined()
    expect((await fails(api.workflowBuilds.repin('2026-10-12.a', { limit: 0 }))).status).toBe(422)
    expect((await fails(api.workflowBuilds.repin('2026-10-12.a', { to: 'nope' }))).status).toBe(422)
  })

  it('re-pins one run and records build_pinned', async () => {
    const api = install()
    const r = await api.workflows.repin('reprice-batch-7f3a', { build: '2026-10-22.c' })
    expect(r).toMatchObject({ id: 'reprice-batch-7f3a', moved: true, build: { set: 's-2026-10c', id: '2026-10-22.c' } })
    expect((await api.workflows.repin('reprice-batch-7f3a', { build: '2026-10-22.c' })).moved).toBe(false)
    const events = await api.workflows.history('reprice-batch-7f3a', 0, 500)
    expect(events[events.length - 1]).toMatchObject({ type: 'build_pinned', data: { build_id: '2026-10-22.c', previous_set: 's-2026-09' } })
    expect((await fails(api.workflows.repin('order-fulfilment-c4b7', {}))).status).toBe(409)
  })

  it('pins a started run and filters the list by build', async () => {
    const api = install()
    const started = await api.workflows.start({ name: 'user-onboarding', build: '2026-10-22.c' })
    expect(started.build).toEqual({ set: 's-2026-10c', id: '2026-10-22.c' })
    const page = await api.workflows.list({ build: 's-2026-10c' })
    expect(page.items.map((w) => w.id)).toContain(started.id)
    expect((await fails(api.workflows.start({ name: 'user-onboarding', build: 'ghost' }))).status).toBe(422)
    expect((await fails(api.workflows.list({ build: 'x', eq: ['customer:acme'] }))).status).toBe(422)
  })
})

describe('mock: a set whose builds were all retired', () => {
  it('can still be re-pinned by its set id, and an empty id is refused', async () => {
    const api = install()
    await api.workflowBuilds.retire('2026-09-30.a', true)
    const set = (await api.workflowBuilds.list()).items.find((s) => s.set === 's-2026-09')!
    expect(set.builds).toEqual([])
    expect(set.pinned).toBeGreaterThan(200)
    expect((await fails(api.workflowBuilds.repin('', {}))).status).toBe(404)
    // a build id of another set is not a set id, and a set id is no build for promote
    expect((await fails(api.workflowBuilds.promote('s-2026-09', '*'))).status).toBe(404)
    const r = await api.workflowBuilds.repin('s-2026-09', { limit: 200 })
    expect(r.moved).toBeGreaterThan(0)
    expect(r.from).toBe('s-2026-09')
  })

  it('the build store offers the set id as the re-pin source', async () => {
    install()
    const store = useWorkflowBuildStore()
    await store.retire('2026-09-30.a', true)
    await store.load()
    expect(store.sets.find((s) => s.set === 's-2026-09')!.builds).toEqual([])
    expect(store.builds.map((b) => b.id)).toEqual(['2026-10-19.b', '2026-10-12.a', '2026-10-22.c']) // newest first within a set
    const r = await store.repin('s-2026-09', {})
    expect(r.moved).toBeGreaterThan(0)
  })
})

describe('mock: scopes', () => {
  it('cancels a scope and refuses the shielded one, twice, and a viewer-free unknown scope', async () => {
    const api = install()
    const id = 'order-fulfilment-9a2e'
    await api.workflows.cancelScope(id, 'checkout', 'customer left, token=abc')
    const detail = await api.workflows.get(id)
    const scope = detail.scopes!.find((s) => s.id === 'checkout')!
    expect(scope).toMatchObject({ status: 'cancelled', cancel_trigger: 'cancel' })
    expect(scope.cancel_reason).toBe('customer left, token=[redacted]')
    expect(detail.steps.find((s) => s.id === 'charge_card')?.status).toBe('cancelled')
    expect((await fails(api.workflows.cancelScope(id, 'checkout'))).status).toBe(409)
    expect((await fails(api.workflows.cancelScope(id, 'cleanup'))).code).toBe('scope_not_cancellable')
    expect((await fails(api.workflows.cancelScope(id, 'ghost'))).status).toBe(404)
    expect((await fails(api.workflows.cancelScope(id, 'notify', 'x'.repeat(501)))).status).toBe(422)
    await api.workflows.cancelScope(id, 'notify', '😀'.repeat(500)) // 500 characters is fine
    expect((await fails(install('viewer').workflows.cancelScope('order-fulfilment-9a2e', 'checkout'))).forbiddenRole).toBe(true)
    const history = await api.workflows.history(id, 0, 500)
    expect(history.map((e) => e.type)).toEqual(expect.arrayContaining(['scope_cancel_requested', 'step_cancelled', 'scope_cancelled']))
  })
})

describe('mock: archive', () => {
  it('pages the list and the events', async () => {
    const api = install()
    const first = await api.workflowArchive.list(undefined, 50)
    expect(first.items).toHaveLength(50)
    expect(first.next_cursor).toBe('50')
    expect(first.items.some((i) => i.unreadable)).toBe(true)
    const all = [...first.items, ...(await api.workflowArchive.list('50', 50)).items, ...(await api.workflowArchive.list('100', 50)).items]
    expect(all).toHaveLength(137)
    const run = await api.workflowArchive.get(first.items[0]!.id, undefined, 200)
    expect(run.events).toHaveLength(200)
    expect(run.events_total).toBe(260)
    const rest = await api.workflowArchive.get(run.id, run.next_after_seq!, 200)
    expect(rest.events).toHaveLength(60)
    expect(rest.next_after_seq).toBeNull()
    expect(rest.events[0]!.seq).toBe(201)
  })

  it('serves a slashed id, a truncated event, a missing state, and replay outcomes', async () => {
    const api = install()
    const slashed = await api.workflowArchive.get('nightly/reconcile/2026-09-30')
    expect(slashed.id).toBe('nightly/reconcile/2026-09-30')
    const ids = (await api.workflowArchive.list(undefined, 50)).items.map((i) => i.id)
    const big = await api.workflowArchive.get(ids[5]!)
    expect(JSON.stringify(big.events)).toContain('$truncated')
    expect((await api.workflowArchive.get(ids[7]!)).detail).toBeNull()
    expect((await fails(api.workflowArchive.get('missing'))).status).toBe(404)
    expect((await api.workflowArchive.replay(ids[0]!)).ok).toBe(true)
    expect((await api.workflowArchive.replay(ids[2]!)).divergence?.kind).toBe('mismatch')
    const redacted = ids[1]!
    expect((await api.workflowArchive.get(redacted)).redacted).toBe(true)
    expect((await fails(api.workflowArchive.replay(redacted))).code).toBe('archive_redacted')
  })

  it('reports the archive in the retention figures', async () => {
    const api = install()
    const r = await api.workflowRetention.get()
    expect(r.archive).toMatchObject({ configured_here: true, failures: 2 })
    expect(r.archive!.recent_failures).toHaveLength(2)
  })
})

describe('stores', () => {
  it('the build store loads, promotes and repins, refreshing the sets', async () => {
    install()
    const store = useWorkflowBuildStore()
    await store.load()
    expect(store.loaded).toBe(true)
    expect(store.stalledCount).toBe(1)
    expect(store.pinnedSets.has('s-2026-09')).toBe(true)
    await store.promote('2026-10-22.c', '*')
    expect(store.sets[0]!.set).toBe('s-2026-10c')
    await store.load(true) // a poll reads the list only
    expect(store.sets).toHaveLength(3)
    const r = await store.repin('2026-09-30.a', { limit: 200 })
    expect(r.moved).toBeGreaterThan(0)
    expect(store.busy).toBe(false)
  })

  it('the archive store pages events without reading one twice, and flags a missing run', async () => {
    install()
    const store = useWorkflowArchiveStore()
    await store.loadList()
    expect(store.items).toHaveLength(50)
    await store.loadList(false)
    expect(store.items).toHaveLength(100)
    expect(new Set(store.items.map((i) => i.id)).size).toBe(100)
    await store.open(store.items[0]!.id)
    expect(store.events).toHaveLength(200)
    expect(store.hasMore).toBe(true)
    await store.loadMoreEvents()
    expect(store.events).toHaveLength(260)
    expect(new Set(store.events.map((e) => e.seq)).size).toBe(260)
    expect(store.hasMore).toBe(false)
    await store.open('nope')
    expect(store.missing).toBe(true)
  })

  it('the workflow store sends the build filter unless attribute filters are on', async () => {
    install()
    const store = useWorkflowStore()
    store.filters.build = 's-2026-09'
    await store.loadList(true)
    expect(store.items.map((w) => w.id)).toContain('reprice-batch-7f3a')
    expect(store.items.every((w) => w.build?.set === 's-2026-09')).toBe(true)
  })
})
