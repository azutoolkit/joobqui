import { ApiError, type Page } from '~/types/api'
import type { Envelope, RealtimeEvent } from '~/types/events'
import type { BulkOutcome, DlqEntry, QueueInfo } from '~/types/queue'
import { throttleProblem } from '~/utils/throttle'
import type { Kpis } from '~/types/telemetry'
import type { HistoryEvent, HistoryEventType, StartWorkflowRequest, WorkflowDetail, WorkflowSummary } from '~/types/workflow'
import { STALE_HEARTBEAT_MS, type WorkerNode } from '~/types/worker'
import type { DlqListQuery, PurgeTarget, WorkflowListQuery } from '~/services/api/contract'
import { Prng } from '~/utils/prng'
import { baseDetail, SCENARIOS } from './scenarios'

const AMBIENT = SCENARIOS.filter((s) => s.ambient !== false)
import { SimEngine, type SimWorkflow } from './sim-engine'
import { latencyAt, queueLatencyAt, throughputAt } from './telemetry'

const HOUR = 3_600_000
const QUEUE_NAMES = ['default', 'mailers', 'billing', 'imports', 'reports', 'webhooks']
const HOSTS = ['worker-eu-1', 'worker-eu-2', 'worker-us-1', 'worker-us-2', 'worker-ap-1']
const MAX_WORKFLOWS = 150
/** Two queues throttled by the JoobQ configuration (read-only) and one from the console. */
const SEED_THROTTLES: Record<string, QueueInfo['throttle']> = {
  mailers: { limit: 100, period_ms: 60_000, source: 'config' },
  webhooks: { limit: 20, period_ms: 1_000, source: 'config' },
  imports: { limit: 500, period_ms: 3_600_000, source: 'console' },
}
const HEARTBEAT_EVERY = 5000
const METRICS_EVERY = 2000
const SPAWN_EVERY = 7000

/** A dead job's failure, shaped like JoobQ's `ErrorContext` (Crystal) or the SDK gateway's `fail` body (other languages). */
interface DeadError {
  type: string
  message: string
  /** Crystal: the frames between the job and the error, innermost first, as `file:line:col in 'method'`. */
  frames?: string[]
  /** SDK workers: the language and its structured frames (outermost first, as the SDKs send them). */
  sdk?: { language: string; frames: { file: string; line: number; function: string }[]; raw: string }
}

// The tail every Crystal job's trace ends with: the JoobQ worker fiber that ran it.
const WORKER_FRAMES = [
  "lib/joobq/src/joobq/middlewares/timeout.cr:24:11 in 'call'",
  "lib/joobq/src/joobq/middlewares/retry.cr:31:9 in 'call'",
  "lib/joobq/src/joobq/worker.cr:262:13 in 'execute'",
  "lib/joobq/src/joobq/worker.cr:118:9 in 'handle_job_async'",
  "/usr/share/crystal/src/fiber.cr:170:11 in 'run'",
  '???',
]

const DEAD_ERRORS: DeadError[] = [
  {
    type: 'Redis::CommandTimeoutError', message: 'Redis command timed out after 2.0s',
    frames: ["lib/redis/src/redis/connection.cr:87:9 in 'read'", "lib/redis/src/redis/client.cr:142:5 in 'run'", "src/services/inventory.cr:58:7 in 'reserve'", "src/jobs/{queue}_job.cr:42:7 in 'perform'"],
  },
  {
    type: 'PG::ConnectionLost', message: 'connection reset by peer',
    frames: ["/usr/share/crystal/src/io/evented.cr:77:7 in 'read'", "lib/pg/src/pq/connection.cr:212:9 in 'read_one_frame'", "lib/db/src/db/pool_statement.cr:29:30 in 'exec'", "src/repositories/ledger_repository.cr:31:5 in 'post_entry'", "src/jobs/{queue}_job.cr:27:9 in 'perform'"],
  },
  {
    type: 'JSON::ParseException', message: "Unexpected char '<' at line 1, column 1",
    frames: ["/usr/share/crystal/src/json/lexer.cr:330:7 in 'raise'", "/usr/share/crystal/src/json/pull_parser.cr:160:9 in 'read_next'", "/usr/share/crystal/src/json/from_json.cr:13:3 in 'from_json'", "src/clients/carrier_client.cr:64:16 in 'quote'", "src/jobs/{queue}_job.cr:35:7 in 'perform'"],
  },
  {
    type: 'HTTP::Client::Error', message: '503 Service Unavailable from payments-gateway',
    frames: ["src/clients/payments_gateway.cr:88:11 in 'capture'", "src/services/billing/charge.cr:22:7 in 'call'", "src/jobs/{queue}_job.cr:51:5 in 'perform'"],
  },
  {
    type: 'Mailer::SmtpError', message: '421 4.7.0 try again later',
    frames: ["lib/carbon_smtp_adapter/src/carbon/smtp_adapter.cr:46:9 in 'deliver_now'", "src/mailers/welcome_mailer.cr:19:5 in 'deliver'", "src/jobs/{queue}_job.cr:18:7 in 'perform'"],
  },
  {
    type: 'DivisionByZeroError', message: 'Division by zero',
    frames: ["/usr/share/crystal/src/int.cr:141:7 in 'check_div_argument'", "/usr/share/crystal/src/int.cr:107:5 in '//'", "src/reports/conversion_report.cr:73:20 in 'rate'", "src/jobs/{queue}_job.cr:29:9 in 'perform'"],
  },
  {
    type: 'FraudModelUnavailable', message: 'risk model endpoint returned 504 after 3 attempts',
    sdk: {
      language: 'python',
      frames: [
        { file: '/srv/billing/app.py', line: 118, function: 'perform' },
        { file: '/srv/billing/fraud/scoring.py', line: 47, function: 'score_transaction' },
        { file: '/usr/local/lib/python3.12/site-packages/httpx/_client.py', line: 1014, function: 'send' },
        { file: '/usr/local/lib/python3.12/site-packages/httpx/_transports/default.py', line: 233, function: 'handle_request' },
        { file: '/usr/local/lib/python3.12/socket.py', line: 720, function: 'readinto' },
      ],
      raw: 'Traceback (most recent call last):\n  File "/srv/billing/app.py", line 118, in perform\n  File "/srv/billing/fraud/scoring.py", line 47, in score_transaction\nFraudModelUnavailable: risk model endpoint returned 504 after 3 attempts',
    },
  },
  {
    type: 'StockReservationError', message: 'inventory-service refused reservation: sku SKU-4410 out of stock',
    sdk: {
      language: 'typescript',
      frames: [
        { file: '/app/dist/jobs/capturePayment.js', line: 64, function: 'perform' },
        { file: '/app/dist/services/inventory.js', line: 31, function: 'InventoryClient.reserve' },
        { file: '/app/node_modules/undici/lib/fetch/index.js', line: 1146, function: 'fetchFinale' },
        { file: 'node:internal/process/task_queues', line: 95, function: 'processTicksAndRejections' },
      ],
      raw: 'StockReservationError: inventory-service refused reservation: sku SKU-4410 out of stock\n    at perform (/app/dist/jobs/capturePayment.js:64:11)',
    },
  },
  {
    type: '*errors.errorString', message: 'carrier API 503 Service Unavailable: DHL Express manifest endpoint timed out',
    sdk: {
      language: 'go',
      frames: [
        { file: '/src/fulfillment/main.go', line: 41, function: 'main.(*LogisticsApp).AllocateShipment' },
        { file: '/src/fulfillment/main.go', line: 77, function: 'main.allocateShipmentJob' },
        { file: '/go/pkg/mod/github.com/azutoolkit/joobq-sdk-go@v0.1.0/joobq.go', line: 802, function: 'joobq.(*Worker[...]).run' },
        { file: '/usr/local/go/src/runtime/asm_amd64.s', line: 1700, function: 'runtime.goexit' },
      ],
      raw: 'carrier API 503 Service Unavailable: DHL Express manifest endpoint timed out',
    },
  },
]

/** The `error` the SDK gateway stores for a failed SDK task (src/services/api/resources/sdk_gateway.cr, fail_task). */
function sdkError(error: DeadError) {
  return { type: error.type, message: error.message, retryable: true, sdk_language: error.sdk!.language, stack_frames: error.sdk!.frames, raw_stacktrace: error.sdk!.raw }
}

interface QueueState {
  name: string
  size: number
  processing: number
  concurrency: number
  paused: boolean
  throttle: QueueInfo['throttle']
  throughput: number
  /** Jobs per second this queue receives at the daily average. */
  weight: number
}

export class MockWorld {
  readonly prng: Prng
  private readonly engine: SimEngine
  private readonly queues = new Map<string, QueueState>()
  private readonly workers = new Map<string, WorkerNode>()
  private readonly workflows = new Map<string, SimWorkflow>()
  private dlq: DlqEntry[] = []
  private readonly listeners = new Set<(event: RealtimeEvent) => void>()
  private counter = 0
  private lastTick: number
  private lastHeartbeat = 0
  private lastMetrics = 0
  private lastSpawn = 0

  constructor(seed = 42, now = Date.now()) {
    this.prng = new Prng(seed)
    this.engine = new SimEngine(this.prng)
    this.lastTick = now
    this.seedQueues()
    this.seedWorkers(now)
    this.seedDlq(now)
    this.seedWorkflows(now)
  }

  onEvent(handler: (event: RealtimeEvent) => void): () => void {
    this.listeners.add(handler)
    return () => this.listeners.delete(handler)
  }

  // ---- the passage of time ------------------------------------------------------------------

  tick(now: number): void {
    const dt = Math.max(0, now - this.lastTick) / 1000
    this.lastTick = now
    this.advanceWorkflows(now)
    this.flowQueues(now, dt)
    if (now - this.lastSpawn > SPAWN_EVERY) this.spawn(now)
    if (now - this.lastHeartbeat > HEARTBEAT_EVERY) this.heartbeat(now)
    if (now - this.lastMetrics > METRICS_EVERY) {
      this.lastMetrics = now
      const by_queue = Object.fromEntries([...this.queues.keys()].map((q) => [q, { p50: Math.round(queueLatencyAt(q, now, 50)), p95: Math.round(queueLatencyAt(q, now, 95)), p99: Math.round(queueLatencyAt(q, now, 99)) }]))
      this.emit('metrics.tick', { ts: now, kpis: this.kpis(now), latency: { p50: Math.round(latencyAt(now, 50)), p95: Math.round(latencyAt(now, 95)), p99: Math.round(latencyAt(now, 99)) }, latency_by_queue: by_queue }, now)
    }
  }

  // ---- reads ---------------------------------------------------------------------------------------

  listWorkflows(query: WorkflowListQuery = {}): Page<WorkflowSummary> {
    const all = [...this.workflows.values()]
      .map((sim) => this.summary(sim))
      .filter((w) => (!query.status || w.status === query.status) && (!query.name || w.name === query.name) && (!query.search || `${w.id} ${w.name}`.toLowerCase().includes(query.search.toLowerCase())))
      .sort((a, b) => b.started_at - a.started_at)
    return this.paginate(all, query.cursor, query.limit ?? 50)
  }

  getWorkflow(id: string): WorkflowDetail {
    return this.engine.state(this.sim(id))
  }

  history(id: string, afterSeq = 0, limit = 500): HistoryEvent[] {
    return this.sim(id).events.filter((e) => e.seq > afterSeq).slice(0, limit)
  }

  listQueues(): QueueInfo[] {
    return [...this.queues.values()].map((q) => this.queueInfo(q))
  }

  listDlq(query: DlqListQuery = {}): Page<DlqEntry> {
    const rows = this.dlq.filter((e) => !query.queue || e.queue === query.queue).sort((a, b) => b.failed_at - a.failed_at)
    return this.paginate(rows, query.cursor, query.limit ?? 50)
  }

  listWorkers(): WorkerNode[] {
    return [...this.workers.values()].sort((a, b) => a.host.localeCompare(b.host))
  }

  kpis(now: number): Kpis {
    const details = [...this.workflows.values()].map((s) => this.summary(s))
    return {
      active_workflows: details.filter((w) => w.status === 'running').length,
      throughput_per_sec: Math.round([...this.queues.values()].reduce((sum, q) => sum + q.throughput, 0) * 10) / 10,
      failed_workflows: details.filter((w) => w.status === 'failed' && now - (w.closed_at ?? 0) < 24 * HOUR).length,
      dlq_count: this.dlq.length,
      worker_nodes: this.listWorkers().filter((w) => now - w.last_heartbeat < STALE_HEARTBEAT_MS).length,
      p99_ms: Math.round(latencyAt(now, 99)),
    }
  }

  // ---- workflow commands -----------------------------------------------------------------------------

  startWorkflow(request: StartWorkflowRequest, now: number, doom = false): WorkflowSummary {
    const scenario = SCENARIOS.find((s) => s.name === request.name)
    if (!scenario) throw new ApiError('not_found', `workflow "${request.name}" is not registered`, 404)
    const id = request.id ?? this.prng.uuid()
    if (this.workflows.has(id)) return this.summary(this.sim(id))

    const specs = scenario.build(this.prng, doom)
    const sim: SimWorkflow = { base: baseDetail(id, scenario, specs), specs, events: [], due: new Map(), timeout_ms: scenario.timeout_ms }
    this.workflows.set(id, sim)
    this.append(sim, now, 'workflow_started', null, null, { workflow_id: id, name: scenario.name, input: request.input ?? null })
    this.publish(sim, this.engine.advance(sim, now), now)
    this.trim()
    return this.summary(sim)
  }

  signal(id: string, name: string, payload: unknown, now: number): void {
    const sim = this.openSim(id)
    const waiting = this.engine.state(sim).steps.find((s) => s.status === 'waiting' && s.signal === name)
    this.publish(sim, [this.record(sim, now, 'signal_received', null, null, { name, payload })], now)
    if (waiting) this.publish(sim, this.engine.external(sim, now, 'step_completed', waiting.id, { output: payload ?? null }).slice(0), now)
  }

  terminate(id: string, reason: string | undefined, now: number): void {
    const sim = this.openSim(id)
    this.publish(sim, [this.record(sim, now, 'workflow_terminated', null, null, { reason: reason ?? 'terminated' })], now)
  }

  cancel(id: string, reason: string | undefined, now: number): void {
    const sim = this.openSim(id)
    this.publish(sim, this.engine.external(sim, now, 'workflow_cancel_requested', null, { reason: reason ?? 'cancelled' }), now)
  }

  retryStep(id: string, stepId: string, now: number): void {
    const sim = this.openSim(id)
    const step = this.engine.state(sim).steps.find((s) => s.id === stepId)
    if (!step || step.status !== 'failed') throw new ApiError('conflict', `step "${stepId}" is not failed`, 409)
    sim.due.set(stepId, now)
    this.publish(sim, this.engine.external(sim, now, 'step_retrying', stepId, { next_attempt: step.attempt + 1, timer_id: `retry:${stepId}:${step.attempt + 1}`, delay_ms: 0 }), now)
  }

  /** Starts a new run with the same name and input as a workflow that ended without completing. */
  redriveWorkflow(id: string, now: number): WorkflowSummary {
    const detail = this.getWorkflow(id)
    if (detail.status === 'running' || detail.status === 'pending' || detail.status === 'completed') {
      throw new ApiError('conflict', `workflow is ${detail.status}; only failed, terminated, cancelled or timed-out runs can be re-driven`, 409)
    }
    return this.startWorkflow({ name: detail.name, input: detail.input }, now)
  }

  // ---- queue and DLQ commands ---------------------------------------------------------------------------

  setPaused(name: string, paused: boolean, now: number): void {
    this.queue(name).paused = paused
    this.emit(paused ? 'queue.paused' : 'queue.resumed', { queue: name }, now)
  }

  setConcurrency(name: string, concurrency: number, now: number): void {
    if (!Number.isInteger(concurrency) || concurrency < 1) throw new ApiError('invalid', 'concurrency must be a positive integer', 422)
    this.queue(name).concurrency = concurrency
    this.emit('queue.resized', { queue: name, concurrency }, now)
  }

  /** Like `PUT /queues/:name/throttle`: 404, then 422 for values out of range, then 409 for a configured throttle. */
  setThrottle(name: string, limit: number, periodMs: number, now: number): void {
    const q = this.queue(name)
    const problem = throttleProblem(limit, periodMs)
    if (problem) throw new ApiError('invalid_request', problem, 422)
    this.notConfigured(q)
    q.throttle = { limit, period_ms: periodMs, source: 'console' }
    this.emit('queue.throttled', { queue: name, limit, period_ms: periodMs }, now)
  }

  /** Like `DELETE /queues/:name/throttle`: removing none is fine; a configured throttle is 409. */
  clearThrottle(name: string, now: number): void {
    const q = this.queue(name)
    this.notConfigured(q)
    q.throttle = null
    this.emit('queue.unthrottled', { queue: name }, now)
  }

  private notConfigured(q: QueueState): void {
    if (q.throttle?.source === 'config') throw new ApiError('conflict', `Queue "${q.name}" is throttled by the JoobQ configuration; change it there`, 409)
  }

  clearQueue(name: string): void {
    this.queue(name).size = 0
  }

  redrive(jids: string[], now: number): BulkOutcome {
    const outcome: BulkOutcome = { succeeded: 0, missing: [], unredrivable: [], conflicted: [] }
    for (const jid of jids) {
      const entry = this.dlq.find((e) => e.jid === jid)
      if (!entry) outcome.missing.push(jid)
      else if (!entry.redrivable) outcome.unredrivable.push(jid)
      else {
        this.dlq = this.dlq.filter((e) => e.jid !== jid)
        this.queue(entry.queue).size += 1
        this.emit('job.enqueued', { jid, queue: entry.queue }, now)
        outcome.succeeded += 1
      }
    }
    return outcome
  }

  purge(target: PurgeTarget): BulkOutcome {
    const doomed = 'jids' in target ? this.dlq.filter((e) => target.jids.includes(e.jid)) : this.dlq.filter((e) => !target.queue || e.queue === target.queue)
    const ids = new Set(doomed.map((e) => e.jid))
    this.dlq = this.dlq.filter((e) => !ids.has(e.jid))
    const missing = 'jids' in target ? target.jids.filter((j) => !ids.has(j)) : []
    return { succeeded: ids.size, missing, unredrivable: [], conflicted: [] }
  }

  // ---- internals ---------------------------------------------------------------------------------------------------

  private emit<T extends RealtimeEvent['type']>(type: T, data: Extract<RealtimeEvent, { type: T }>['data'], ts: number): void {
    if (this.listeners.size === 0) return
    const event = { v: 1, id: `${ts}-${++this.counter}`, ts, type, data } as Envelope<T, typeof data> as RealtimeEvent
    this.listeners.forEach((h) => h(event))
  }

  private record(sim: SimWorkflow, ts: number, type: HistoryEventType, step_id: string | null, attempt: number | null, data: Record<string, unknown> | null): HistoryEvent {
    const event: HistoryEvent = { seq: sim.events.length + 1, ts, type, step_id, attempt, data }
    sim.events.push(event)
    return event
  }

  private append = this.record.bind(this)

  private publish(sim: SimWorkflow, events: HistoryEvent[], now: number): void {
    if (events.length === 0) return
    for (const event of events) this.emit('history.appended', { workflow_id: sim.base.id, event }, now)
    const state = this.engine.state(sim)
    this.emit('workflow.updated', { id: sim.base.id, status: state.status, seq: state.seq }, now)
  }

  private advanceWorkflows(now: number): void {
    for (const sim of this.workflows.values()) {
      const due = this.engine.nextDue(sim)
      if (due !== null && due <= now) this.publish(sim, this.engine.advance(sim, now), now)
    }
  }

  private spawn(now: number): void {
    this.lastSpawn = now
    const open = [...this.workflows.values()].filter((s) => this.engine.state(s).status === 'running').length
    if (open < 25) this.startWorkflow({ name: this.prng.pick(AMBIENT).name, input: { tenant: this.prng.pick(['acme', 'globex', 'initech', 'umbrella']) } }, now)
  }

  private flowQueues(now: number, dt: number): void {
    for (const q of this.queues.values()) {
      const load = throughputAt(now) / 140
      const arrivals = Math.round(q.weight * load * dt * (0.7 + this.prng.next() * 0.6))
      const capacity = q.paused ? 0 : Math.round(q.concurrency * 6.5 * dt * (0.8 + this.prng.next() * 0.4))
      const served = Math.min(q.size + arrivals, capacity)
      q.size = Math.max(0, q.size + arrivals - served)
      q.processing = q.paused ? 0 : Math.min(q.concurrency, Math.round(q.size > 0 ? q.concurrency * 0.9 : q.concurrency * load * 0.5))
      q.throughput = dt > 0 ? Math.round((q.throughput * 0.6 + (served / dt) * 0.4) * 10) / 10 : q.throughput
      if (served > 0 && this.prng.chance(0.5)) this.sampleJobEvents(q, now)
    }
  }

  private sampleJobEvents(q: QueueState, now: number): void {
    const jid = this.prng.uuid()
    this.emit('job.started', { jid, queue: q.name, worker_id: `${q.name}-worker-${this.prng.int(1, q.concurrency)}` }, now)
    if (this.prng.chance(0.015)) {
      const error = this.prng.pick(DEAD_ERRORS)
      this.dlq.push(this.deadEntry(q.name, now, error, true))
      this.emit('job.failed', { jid, queue: q.name, error: error.message }, now)
      this.emit('job.dead', { jid, queue: q.name }, now)
    } else this.emit('job.completed', { jid, queue: q.name }, now)
  }

  private heartbeat(now: number): void {
    this.lastHeartbeat = now
    for (const w of this.workers.values()) {
      w.last_heartbeat = now
      w.cpu_pct = Math.max(2, Math.min(95, Math.round((w.cpu_pct + this.prng.gaussian() * 6) * 10) / 10))
      w.rss_kb = Math.max(120_000, Math.round(w.rss_kb + this.prng.gaussian() * 3000))
      w.fibers_active = Math.max(0, Math.round(w.concurrency * (0.3 + (w.cpu_pct / 100) * 0.8)))
      this.emit('worker.heartbeat', { ...w }, now)
    }
  }

  private queueInfo(q: QueueState): QueueInfo {
    const running = this.listWorkers().filter((w) => w.queues.includes(q.name)).length
    return {
      name: q.name, size: q.size, processing: q.processing, dead: this.dlq.filter((e) => e.queue === q.name).length,
      workers_total: q.concurrency, workers_running: q.paused ? 0 : Math.min(q.concurrency, Math.max(running, 1) * Math.ceil(q.concurrency / Math.max(running, 1))),
      concurrency: q.concurrency, paused: q.paused, throttle: q.throttle, throughput: q.throughput,
    }
  }

  private summary(sim: SimWorkflow): WorkflowSummary {
    const { steps, compensations: _c, input: _i, output: _o, failure: _f, cancel_requested: _x, cancel_trigger: _t, compensating: _y, compensation_incomplete: _z, queries: _q, ...summary } = this.engine.state(sim)
    return { ...summary, steps_total: steps.length }
  }

  private sim(id: string): SimWorkflow {
    const sim = this.workflows.get(id)
    if (!sim) throw new ApiError('not_found', `workflow "${id}" not found`, 404)
    return sim
  }

  private openSim(id: string): SimWorkflow {
    const sim = this.sim(id)
    const { status } = this.engine.state(sim)
    if (status !== 'running' && status !== 'pending') throw new ApiError('conflict', `workflow is already ${status}`, 409)
    return sim
  }

  private queue(name: string): QueueState {
    const q = this.queues.get(name)
    if (!q) throw new ApiError('not_found', `queue "${name}" not found`, 404)
    return q
  }

  private paginate<T>(rows: T[], cursor: string | undefined, limit: number): Page<T> {
    const start = cursor ? Number(cursor) : 0
    const end = start + limit
    return { items: rows.slice(start, end), next_cursor: end < rows.length ? String(end) : null }
  }

  private trim(): void {
    if (this.workflows.size <= MAX_WORKFLOWS) return
    const oldest = [...this.workflows.values()].filter((s) => !['pending', 'running'].includes(this.engine.state(s).status)).sort((a, b) => a.events[0]!.ts - b.events[0]!.ts)[0]
    if (oldest) this.workflows.delete(oldest.base.id)
  }

  // ---- seed data -------------------------------------------------------------------------------------------------------

  private seedQueues(): void {
    const weights = [38, 16, 9, 6, 4, 22]
    QUEUE_NAMES.forEach((name, i) => {
      this.queues.set(name, {
        name, size: this.prng.int(0, 40), processing: 0, concurrency: this.prng.pick([4, 6, 8, 10, 12]), paused: false,
        throttle: SEED_THROTTLES[name] ?? null, throughput: 0, weight: weights[i]!,
      })
      // Start in a busy steady state rather than idle until the first tick.
      const q = this.queues.get(name)!
      q.processing = Math.round(q.concurrency * 0.6)
      q.throughput = Math.round(q.weight * 0.9 * 10) / 10
    })
  }

  private seedWorkers(now: number): void {
    HOSTS.forEach((host, i) => {
      const queues = QUEUE_NAMES.filter((_, q) => (q + i) % 2 === 0 || q === 0)
      this.workers.set(`${host}:${4000 + i}`, {
        id: `${host}:${4000 + i}`, host: `${host}.internal`, pid: 4000 + i, version: '0.4.2', started_at: now - this.prng.int(2, 300) * 60_000, status: 'running',
        queues, concurrency: this.prng.pick([8, 10, 12, 16]), fibers_active: 0, rss_kb: this.prng.int(180_000, 520_000), cpu_pct: this.prng.int(8, 55), last_heartbeat: now,
      })
    })
  }

  private deadEntry(queue: string, failed_at: number, error: DeadError, redrivable: boolean): DlqEntry {
    const jid = this.prng.uuid()
    const job = redrivable
      ? {
          jid, queue, status: 'dead', retries: 0, max_retries: 5, expires: failed_at + 3 * 24 * HOUR,
          error: error.sdk ? sdkError(error) : {
            failed_at: new Date(failed_at).toISOString(), message: error.message, error_type: 'implementation_error', error_class: error.type, retry_count: 5, cause: '',
            // As JoobQ's ErrorContext stores it: `inspect_with_backtrace`, line by line, stripped.
            backtrace: [`${error.message} (${error.type})`, ...[...(error.frames ?? []), ...WORKER_FRAMES].map((f) => `from ${f.replace('{queue}', queue)}`)].join('\n'),
            system_context: { hostname: this.prng.pick(HOSTS), process_id: String(this.prng.int(1000, 9999)), crystal_version: '1.22.0' },
          },
          user_id: this.prng.int(1000, 99_999), payload: { attempt_token: this.prng.uuid().slice(0, 8), amount_cents: this.prng.int(500, 250_000) },
        }
      : { jid, queue, status: 'Dead', original_job_data: '{"jid":"' + jid + '","queue":"' + queue + '","payl' }
    return { jid, queue, failed_at, error: redrivable ? error.message : 'Job could not be parsed', job, redrivable }
  }

  private seedDlq(now: number): void {
    for (let i = 0; i < 37; i++) {
      this.dlq.push(this.deadEntry(this.prng.pick(QUEUE_NAMES), now - this.prng.int(1, 5 * 24 * 60) * 60_000, this.prng.pick(DEAD_ERRORS), i % 11 !== 0))
    }
  }

  /** Builds a believable past: runs started over the last hours, advanced to now. */
  private seedWorkflows(now: number): void {
    const starts = Array.from({ length: 42 }, () => now - Math.floor(this.prng.next() ** 1.6 * 6 * HOUR) - 20_000).sort((a, b) => a - b)
    for (const [index, startedAt] of starts.entries()) {
      const listeners = new Set(this.listeners)
      this.listeners.clear() // history is silent
      const summary = this.startWorkflow({ name: this.prng.pick(AMBIENT).name, input: { tenant: this.prng.pick(['acme', 'globex', 'initech']) } }, startedAt, index % 3 === 1)
      const sim = this.sim(summary.id)
      let t = startedAt
      for (let guard = 0; guard < 400 && t < now; guard++) {
        const due = this.engine.nextDue(sim)
        if (due === null) {
          const waiting = this.engine.state(sim).steps.find((s) => s.status === 'waiting')
          if (!waiting || now - t < 15 * 60_000 || this.prng.chance(0.3)) break // stays parked on its signal
          this.engine.external(sim, t + 2000, 'signal_received', null, { name: waiting.signal, payload: { by: 'ops@example.com' } })
          this.engine.external(sim, t + 2000, 'step_completed', waiting.id, { output: { by: 'ops@example.com' } })
          t += 2000
          continue
        }
        t = Math.min(now, Math.max(t, due))
        this.engine.advance(sim, t)
      }
      listeners.forEach((l) => this.listeners.add(l))
    }
  }
}
