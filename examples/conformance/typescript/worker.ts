// TypeScript conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
import { createHash } from 'node:crypto'
// #region sdk-install
import {
  type ExecutionContext,
  type TaskMiddleware,
  JoobQClient,
  JoobQWorker,
  NonRetryableError,
  compensation,
  defineJob,
  gate,
  input,
  output,
  retryPolicy,
  updateInput,
  workflow,
} from '../../../sdks/typescript/src/index.ts'
// #endregion sdk-install

const env = (k: string) => process.env[k] as string
const LANG = env('CONF_LANG')
const QUEUE = env('CONF_QUEUE')
const WF_QUEUE = env('CONF_WF_QUEUE')
const RESULTS = env('CONF_RESULTS_QUEUE')

class App {
  readonly marker = env('CONF_APP_MARKER')
  private readonly calls = new Map<string, number>()
  private readonly traces = new Map<string, string[]>() // worker_middleware: task id -> what ran, in order
  // One event loop: no lock needed, the append and the copy cannot interleave with another task.
  trace(taskId: string, mark: string): string[] {
    const marks = this.traces.get(taskId) ?? []
    marks.push(mark)
    this.traces.set(taskId, marks)
    return [...marks]
  }
  traceOf(taskId: string): string[] {
    return [...(this.traces.get(taskId) ?? [])]
  }
  count(key: string): number {
    const n = (this.calls.get(key) ?? 0) + 1
    this.calls.set(key, n)
    return n
  }
}
type Ctx = ExecutionContext<App>

const report = (ctx: Ctx, scenario: string, payload: any, values: Record<string, unknown> = {}) =>
  ctx.enqueueJob({ queue: RESULTS, jobType: 'conf.result', payload: { scenario, probe: payload.probe, now_ms: Date.now(), ...values } })
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

// #region job-sealed
const sealed = defineJob<App>({
  name: 'conf.sealed', queue: QUEUE, encryptedFields: ['card_number'],
  perform: async (p, ctx) => report(ctx, 'sealed', p, {
    card_sha256: createHash('sha256').update(p.card_number).digest('hex'), enqueued_before_ms: p.enqueued_before_ms,
  }),
})
// #endregion job-sealed
const runat = defineJob<App>({
  name: 'conf.runat', queue: QUEUE,
  perform: async (p, ctx) => report(ctx, 'runat', p, { enqueued_before_ms: p.enqueued_before_ms }),
})
const opt = defineJob<App>({
  name: 'conf.opt', queue: QUEUE,
  perform: async (p, ctx) => report(ctx, 'opt', p, { tag: p.tag }),
})
const uniqueslow = defineJob<App>({
  name: 'conf.uniqueslow', queue: QUEUE,
  perform: async (p, ctx) => { await sleep(2000); return report(ctx, 'uniqueslow', p, { n: p.n }) },
})
const jobs = [
  // #region job-define
  defineJob<App>({ name: 'conf.context', queue: QUEUE, perform: async (p, ctx) =>
    report(ctx, 'context', p, { app_marker: ctx.app.marker, tenant: ctx.context.tenant_id, x: p.x }) }),
  // #endregion job-define
  // #region job-retry
  defineJob<App>({ name: 'conf.retry', queue: QUEUE, retries: 3, perform: async (p, ctx) => {
    if (ctx.attempt < 3) throw new Error(`transient failure on attempt ${ctx.attempt}`)
    return report(ctx, 'retry', p, { attempt: ctx.attempt })
  } }),
  defineJob<App>({ name: 'conf.dead', queue: QUEUE, perform: async (p, ctx) => {
    await report(ctx, 'dead_attempt', p)
    throw new NonRetryableError(`permanent failure ${p.probe}`)
  } }),
  // #endregion job-retry
  defineJob<App>({ name: 'conf.exhaust', queue: QUEUE, retries: 1, perform: async (p) => { throw new Error(`always failing ${p.probe}`) } }),
  sealed,
  runat,
  opt,
  // #region job-delay
  defineJob<App>({ name: 'conf.produce', queue: QUEUE, perform: async (p, ctx) => {
    const before = Date.now() // before the call: the gateway counts the delay from when it receives it
    const res = await ctx.enqueue(sealed, { probe: p.probe, card_number: p.card_number, enqueued_before_ms: before }, { delayMs: 1500 })
    return report(ctx, 'produce', p, { jid: res.jid })
  } }),
  // #endregion job-delay
  // #region job-run-at
  defineJob<App>({ name: 'conf.produce_runat', queue: QUEUE, perform: async (p, ctx) => {
    const before = Date.now() // before the call: the gateway computes run_at relative to when it receives it
    const res = await ctx.enqueue(runat, { probe: p.probe, enqueued_before_ms: before }, { runAtMs: before + 1500 })
    return report(ctx, 'produce_runat', p, { jid: res.jid })
  } }),
  // #endregion job-run-at
  // #region job-options
  defineJob<App>({ name: 'conf.produce_options', queue: QUEUE, perform: async (p, ctx) => {
    const key = `optkey-${p.probe}` // same unique key on both enqueues: the second is deduplicated
    await ctx.enqueue(opt, { probe: p.probe, tag: 'first' }, { expiresMs: 3600000, timeoutMs: 60000, uniqueKey: key, uniqueTtlMs: 60000 })
    await ctx.enqueue(opt, { probe: p.probe, tag: 'second' }, { uniqueKey: key, uniqueTtlMs: 60000 })
    return report(ctx, 'produce_options', p)
  } }),
  // #endregion job-options
  defineJob<App>({ name: 'conf.sched', queue: QUEUE, perform: async (p, ctx) => report(ctx, 'sched', p) }),
  // #region schedule
  defineJob<App>({ name: 'conf.register_sched', queue: QUEUE, perform: async (p, ctx) => {
    const probe = p.probe
    const res = await ctx.registerSchedule(`conf-sched-${LANG}-${probe}`, 'conf.sched', QUEUE, { every: '3 seconds', payload: { probe } })
    return report(ctx, 'register_sched', p, { id: res.id })
  } }),
  // #endregion schedule
  // #region rate-limit
  defineJob<App>({ name: 'conf.ratelimit', queue: QUEUE, perform: async (p, ctx) => {
    const key = `rl-${p.probe}` // limit 2 per 60s: first two allowed, third denied with a retry-after
    const r1 = await ctx.rateLimit(key, 2, 60000)
    const r2 = await ctx.rateLimit(key, 2, 60000)
    const r3 = await ctx.rateLimit(key, 2, 60000)
    return report(ctx, 'ratelimit', p, { allowed1: r1.allowed, allowed2: r2.allowed, allowed3: r3.allowed, retry3: r3.retryAfterMs })
  } }),
  // #endregion rate-limit
  defineJob<App>({ name: 'conf.batchmember', queue: QUEUE, perform: async (p) => {
    if (p.fail) throw new Error('batch member failed on purpose')
    return { n: p.n }
  } }),
  // #region batch
  defineJob<App>({ name: 'conf.produce_batch', queue: QUEUE, perform: async (p, ctx) => {
    const members = [1, 2, 3].map((n) => ({ queue: QUEUE, jobType: 'conf.batchmember', payload: { probe: p.probe, n, fail: n === 3 }, maxRetries: 0 }))
    const done = { queue: QUEUE, jobType: 'conf.batchdone', payload: { probe: p.probe } }
    const res = await ctx.createBatch(members, { onComplete: done, onFailure: done, description: `conformance ${p.probe}` })
    return report(ctx, 'produce_batch', p, { batch_id: res.batchId, total: res.total })
  } }),
  defineJob<App>({ name: 'conf.batchdone', queue: QUEUE, perform: async (p, ctx) => {
    const batch = p.batch // {id, kind, total, succeeded, failed}
    const status = (await ctx.getBatch(batch.id)).status
    return report(ctx, 'batchdone', p, { kind: batch.kind, total: batch.total, succeeded: batch.succeeded, failed: batch.failed, status })
  } }),
  // #endregion batch
  // #region client-reads
  defineJob<App>({ name: 'conf.wfclient', queue: QUEUE, perform: async (p, ctx) => {
    const wf = p.wf_id
    const doubled = await ctx.queryWorkflow(wf, 'doubled')
    const run = await ctx.describeWorkflow(wf)
    const events = await ctx.workflowHistory(wf)
    const changed = await ctx.upsertWorkflowAttributes(wf, { conf_tag: p.probe })
    await ctx.signalWorkflow(wf, 'release', { by: p.probe })
    const result = await ctx.workflowResult(wf, 20000)
    return report(ctx, 'wfclient', p, {
      doubled, status: run.status, closed: run.closed, events: events.length, tag: changed.attributes?.conf_tag,
      result_status: result.status, result_closed: result.closed,
    })
  } }),
  // #endregion client-reads
  // #region wf-update-client
  defineJob<App>({ name: 'conf.wfupdate', queue: QUEUE, perform: async (p, ctx) => {
    const outcome = await ctx.updateWorkflow(p.wf_id, 'echo', { v: p.probe }, { waitMs: 10000 })
    return report(ctx, 'wfupdate', p, { status: outcome.status, got: outcome.result?.got })
  } }),
  // #endregion wf-update-client
  uniqueslow,
  // #region job-unique-mode
  defineJob<App>({ name: 'conf.produce_unique', queue: QUEUE, perform: async (p, ctx) => {
    const key = `um-${p.probe}` // same key + until_executed: the second enqueue is deduplicated while the first runs
    await ctx.enqueue(uniqueslow, { probe: p.probe, n: 1 }, { uniqueKey: key, uniqueMode: 'until_executed' })
    await ctx.enqueue(uniqueslow, { probe: p.probe, n: 2 }, { uniqueKey: key, uniqueMode: 'until_executed' })
    return report(ctx, 'produce_unique', p)
  } }),
  // #endregion job-unique-mode
  defineJob<App>({ name: 'conf.reenqueue_unique', queue: QUEUE, perform: async (p, ctx) => {
    const key = `um-${p.probe}` // once the first run has executed, the lock is released and this enqueue is accepted
    await ctx.enqueue(uniqueslow, { probe: p.probe, n: 3 }, { uniqueKey: key, uniqueMode: 'until_executed' })
    return report(ctx, 'reenqueue_unique', p)
  } }),
  defineJob<App>({ name: 'conf.mw', queue: QUEUE, perform: async (_p, ctx) => {
    ctx.app.trace(ctx.task.id, 'handler')
    return { x: 1 }
  } }),
  defineJob<App>({ name: 'conf.mw_skip', queue: QUEUE, perform: async (p, ctx) => {
    await report(ctx, 'mw_skip_ran', p) // must never run: m2 does not call next
    return { ran: true }
  } }),
  defineJob<App>({ name: 'conf.slow', queue: QUEUE, perform: async (p, ctx) => { await sleep(p.ms ?? 2500); return report(ctx, 'slow', p) } }),
]

const MW_TASKS = ['conf.mw', 'conf.mw_skip']
// #region middleware
// Outer middleware: runs first, reports what ran inside it and the output it got back.
const m1: TaskMiddleware<App> = async (ctx, next) => {
  if (!MW_TASKS.includes(ctx.task.name)) return next()
  ctx.app.trace(ctx.task.id, 'm1')
  const out = await next()
  await report(ctx, 'mw', ctx.task.payload, { trace: ctx.app.traceOf(ctx.task.id), output: out })
  return out
}
// Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next.
const m2: TaskMiddleware<App> = async (ctx, next) => {
  if (!MW_TASKS.includes(ctx.task.name)) return next()
  ctx.app.trace(ctx.task.id, 'm2')
  if (ctx.task.name === 'conf.mw_skip') return { skipped: true }
  return { wrapped: await next() }
}
// #endregion middleware

const wf = (kind: string) => workflow<App>(`conf-${kind}-${LANG}`, { taskQueue: WF_QUEUE })
const value = (v: number) => async () => ({ v })
const ok = async () => ({ ok: true })
const branch = async () => { const start = Date.now(); await sleep(1500); return { start_ms: start, end_ms: Date.now() } }
// #region wf-non-retryable-error
// The `nonretry` workflow lists this as non-retryable: its `name` is the error type (`error_class`) the engine matches.
class CardDeclined extends Error {
  constructor(message: string) {
    super(message)
    this.name = 'CardDeclined'
  }
}
// #endregion wf-non-retryable-error
const timed = async () => { const start = Date.now(); await sleep(300); return { start_ms: start, end_ms: Date.now() } }
const declined = async () => { throw new CardDeclined('card declined') }
// #region wf-heartbeat-activity
// Attempt 1 never beats and is timed out by heartbeatMs; later attempts beat and finish.
const beating = async (_i: any, ctx: Ctx) => {
  if (ctx.attempt === 1) { await sleep(6000); return { attempt: ctx.attempt } }
  for (let n = 0; n < 10; n++) { await ctx.heartbeat(); await sleep(200) }
  return { attempt: ctx.attempt }
}
// #endregion wf-heartbeat-activity
const sleepy = async () => { await sleep(4000); return { ok: true } }
const charge = async () => { throw new NonRetryableError('card declined') }
const check = async () => ({ go: false, yes: true })
const pre = async () => ({ x: 5 })
const count = async (i: any) => { const n = i.n + 1; return { n, more: n < 3 } }
const releaseHold = async (i: any) => ({ released_hold: i })
// #region wf-scope-activity
// Runs until its scope is cancelled: ctx.heartbeat() answers true once a cancel was asked for.
const longStep = async (_i: any, ctx: Ctx) => {
  for (let n = 0; n < 150; n++) {
    if (await ctx.heartbeat()) return { stopped: true }
    await sleep(200)
  }
  return { stopped: false }
}
// #endregion wf-scope-activity
// #region wf-update-handler
const rename = async (i: any) => ({ renamed: i.name })
// #endregion wf-update-handler
const workflows = [
  // #region wf-steps
  wf('steps')
    .step('a', async (i: any, ctx: Ctx) => ({ doubled: i.x * 2, marker: ctx.app.marker, tenant: ctx.context.tenant_id }), { input: { x: input('x') } })
    .step('b', async (i: any) => ({ plus_one: i.v + 1 }), { input: { v: output('a', 'doubled') } }),
  // #endregion wf-steps
  // #region wf-retry
  wf('retry').step('flaky', async (_i: any, ctx: Ctx) => {
    const calls = ctx.attempt // the engine retries the step: its attempt number counts the calls
    if (calls < 3) throw new Error(`flaky call ${calls}`)
    return { calls }
  }, { retry: retryPolicy({ attempts: 3, initialMs: 100 }) }),
  // #endregion wf-retry
  // #region wf-saga
  wf('saga')
    .step('reserve', async (i: any) => ({ reservation: `res-${i.probe}` }), {
      input: { probe: input('probe') },
      compensate: compensation(async (i: any) => ({ released: i }), { input: output('reserve', 'reservation') }),
    })
    .step('charge', charge),
  // #endregion wf-saga
  // #region wf-parallel
  wf('parallel')
    .parallel((b) => { b.step('p1', value(1)).step('p2', value(2)) })
    .step('join', async (i: any) => ({ sum: i.a + i.b }), { input: { a: output('p1', 'v'), b: output('p2', 'v') } }),
  // #endregion wf-parallel
  // #region wf-signal
  wf('signal')
    .step('before', async () => ({ ok: true }))
    .waitFor('approval', { signal: 'approve', timeoutMs: 60000 })
    .step('after', async (i: any) => ({ approved_by: i.by }), { input: { by: output('approval', 'by') } }),
  // #endregion wf-signal
  // #region wf-timer
  wf('timer').timer('pause', { forMs: 3000 }).step('after', async () => ({ now_ms: Date.now() })),
  // #endregion wf-timer
  wf('resume')
    .step('first', async (_i: any, ctx: Ctx) => ({ attempt: ctx.attempt, pid: process.pid }))
    .step('slow', async (_i: any, ctx: Ctx) => { if (ctx.attempt === 1) await sleep(60000); return { attempt: ctx.attempt } }, { retry: retryPolicy({ attempts: 3, initialMs: 100 }) }),
  wf('overlap').parallel((b) => { b.step('s1', branch).step('s2', branch) }),
  // #region wf-query
  wf('query')
    .step('a', async (i: any) => ({ doubled: i.x * 2 }), { input: { x: input('x') } })
    .waitFor('hold', { signal: 'release', timeoutMs: 60000 })
    .step('b', ok)
    .query('doubled', output('a', 'doubled'))
    .query('who', input('who'))
    .query('released_by', output('hold', 'by')),
  // #endregion wf-query
  wf('blueprint')
    .step('first', ok, { retry: retryPolicy({ attempts: 2, initialMs: 100 }) })
    .parallel((b) => { b.step('left', ok).step('right', ok) })
    .waitFor('gate', { signal: 'go', timeoutMs: 60000 })
    .step('last', ok),
  // #region wf-after
  wf('after').parallel((b) => { b.step('a1', timed).step('a2', timed, { after: ['a1'] }) }),
  // #endregion wf-after
  // #region wf-non-retryable
  wf('nonretry').step('decline', declined, { retry: retryPolicy({ attempts: 5, initialMs: 10, nonRetryable: ['CardDeclined'] }) }),
  // #endregion wf-non-retryable
  // #region wf-heartbeat
  wf('heartbeat').step('beat', beating, { heartbeatMs: 2500, retry: retryPolicy({ attempts: 2, initialMs: 10 }) }),
  // #endregion wf-heartbeat
  // #region wf-timeout
  workflow<App>(`conf-deadline-${LANG}`, { taskQueue: WF_QUEUE, timeoutMs: 1500 }).step('slow', sleepy),
  // #endregion wf-timeout
  // #region wf-only-if
  wf('cond').step('check', check).step('skipped', ok, { onlyIf: output('check', 'go') })
    .step('ran', ok, { onlyIf: output('check', 'yes') }),
  // #endregion wf-only-if
  // #region wf-child
  wf('parent').step('pre', pre).child('kid', `conf-steps-${LANG}`, { input: { x: output('pre', 'x') } }),
  // #endregion wf-child
  // #region wf-continue-as-new
  wf('loop').step('count', count, { input: { n: input('n') } })
    .continueAsNew({ input: { n: output('count', 'n') }, onlyIf: output('count', 'more') }),
  // #endregion wf-continue-as-new
  // #region wf-wait-compensation
  wf('waitsaga').timer('hold', { forMs: 300, compensate: compensation(releaseHold, { input: output('hold') }) })
    .step('charge', charge),
  // #endregion wf-wait-compensation
  // #region wf-scope
  wf('scoped').scope('optional', (s) => { s.step('long', longStep, { heartbeatMs: 5000 }) })
    .step('after', ok),
  wf('shield').step('charge', charge)
    .scope('cleanup', (s) => { s.step('tidy', ok) }, { nonCancellable: true }),
  // #endregion wf-scope
  // #region wf-update
  wf('upd').waitFor('hold', { signal: 'go', timeoutMs: 60000 })
    .update('rename', rename, { validate: updateInput('name'), message: 'name is required' })
    .update('echo', null, { result: { got: updateInput() } }),
  // #endregion wf-update
  // #region wf-change-gate
  wf('gated').change('fmt', { max: 2 })
    .step('old_way', ok, { gate: gate('fmt', { max: 1 }) })
    .step('new_way', ok, { gate: gate('fmt', { min: 2 }) }),
  // #endregion wf-change-gate
]

// #region worker
const client = new JoobQClient(env('JOOBQ_GATEWAY_URL'), env('JOOBQ_SDK_TOKEN'))
const worker = new JoobQWorker<App>(client, {
  workerId: env('CONF_WORKER_ID'), taskQueues: [QUEUE, WF_QUEUE], app: new App(), appContext: new App(),
  concurrency: 8, serviceName: `conformance-${LANG}`, leaseTtlMs: Number(process.env.CONF_LEASE_TTL_MS ?? 30000),
} as any)
for (const j of jobs) worker.registerJob(j)
for (const w of workflows) worker.registerWorkflow(w)
worker.use(m1).use(m2) // first registered = outermost
await worker.start()
// #endregion worker
process.exit(0)
