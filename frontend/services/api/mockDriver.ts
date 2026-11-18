import { ALL_FEATURES_ON, ApiError, type Capabilities, type Role } from '~/types/api'
import type { RangeKey } from '~/types/telemetry'
import { MockAlerts } from '~/mock/alerts'
import { createMockAdmin } from '~/mock/admin'
import { createMockMfa } from '~/mock/mfa'
import { MockTransport } from '~/mock/transport'
import { summary } from '~/mock/telemetry'
import { MockJobs } from '~/mock/jobs'
import { MockWorld } from '~/mock/world'
import { SCENARIOS } from '~/mock/scenarios'
import { mockDefinitionNames, pageDefinitions } from '~/utils/definitions'
import { bulkWorkflows } from '~/mock/bulkWorkflows'
import { MockSchedules } from '~/mock/schedules'
import { MockWorkflowFeatures } from '~/mock/workflowFeatures'
import { MockWorkflowSchedules } from '~/mock/workflowSchedules'
import { MockBuilds } from '~/mock/workflowBuilds'
import { MockArchive } from '~/mock/workflowArchive'
import { MockSettings } from '~/mock/settings'
import { MockWorkerJoin } from '~/mock/workerJoin'
import type { JoobqApi } from './contract'

// What the Compose file's server suggests to its wizard (no password).
const MOCK_SUGGESTED = { redis_url: 'redis://redis:6379', database_url: 'postgres://joobqui@postgres:5432/joobqui' }

export interface MockOptions {
  seed?: number
  /** Simulated round-trip time range in ms. */
  latencyMs?: [number, number]
  /** Probability that a command (not a read) fails, to exercise rollback paths. */
  failureRate?: number
  /** The role the signed-in mock user has (default admin), to try the read-only console. */
  role?: Role
  now?: () => number
  /** `down` means no process fires workflow schedules (`?scheduler=down` on the URL). */
  scheduler?: 'alive' | 'down'
  /** Capability flags to report as false, to see the console without them (`?without=workflow_updates,workflow_schedules` on the URL). */
  without?: string[]
  /** Made-up registered workflows on top of the scenarios, to see the list with thousands of names (`?definitions=1500` on the URL); starting one is not simulated. */
  definitions?: number
}

const capabilitiesWithout = (without: string[]): Capabilities => ({
  api_version: 1,
  versions: { joobq: '0.4.2', joobq_pro: '0.2.0', joobqui: 'mock' },
  sign_up: 'open',
  features: { ...ALL_FEATURES_ON, ...Object.fromEntries(without.map((f) => [f, false])) },
  limits: { max_page: 200, max_payload_bytes: 262_144 },
})

/** A complete in-browser backend: the console runs against it with no server at all. */
export function createMockDriver(options: MockOptions = {}): JoobqApi & { world: MockWorld } {
  const { seed = 42, latencyMs = [60, 220], failureRate = 0.03, role = 'admin', now = Date.now, scheduler = 'alive', without = [], definitions = 0 } = options
  const capabilities = capabilitiesWithout(without)
  const definitionNames = mockDefinitionNames(SCENARIOS.map((s) => s.name), definitions)
  const world = new MockWorld(seed, now())
  const alerts = new MockAlerts(now())
  const jobs = new MockJobs(world, seed)
  const schedules = new MockSchedules(now)
  const features = new MockWorkflowFeatures(world, now)
  const workflowSchedules = new MockWorkflowSchedules(
    now, features, scheduler === 'alive' ? { in_process: false, leader_alive: true, lease_ms_left: 21_000 } : { in_process: false, leader_alive: false, lease_ms_left: null }, () => features.catalog().items,
  )
  const builds = new MockBuilds(features, now)
  const archive = new MockArchive(now)
  const settings = new MockSettings(now, () => capabilities.features.siem_streaming !== false)
  const workerJoin = new MockWorkerJoin(now)
  const jitter = () => new Promise<void>((resolve) => setTimeout(resolve, latencyMs[0] + Math.random() * (latencyMs[1] - latencyMs[0])))

  const second = createMockMfa(() => jitter(), () => false)

  async function read<T>(fn: () => T): Promise<T> {
    await jitter()
    return fn()
  }

  /** What the server's role check answers a viewer (403 before the action). */
  function operator(): void {
    if (role === 'viewer') throw new ApiError('forbidden_role', 'This needs the operator role.', 403)
  }

  /** What the server answers anyone but an admin on the Settings routes. */
  function adminOnly(): void {
    if (role !== 'admin') throw new ApiError('forbidden_role', 'This needs the admin role.', 403)
  }

  async function command<T>(fn: () => T): Promise<T> {
    await jitter()
    if (Math.random() < failureRate) throw new ApiError('unavailable', 'Simulated failure (mock mode): the request did not go through.', 503)
    return fn()
  }

  let setupVerified = false
  return {
    mode: 'mock',
    world,
    capabilities: () => read(() => capabilities),
    session: {
      current: () => read(() => ({ user: 'demo', expires_at: null, role })),
      login: (user) => read(() => (second.challenge(user), { user, expires_at: null, role })),
      logout: () => read(() => undefined),
      completeMfa: async (challenge, code) => (await second.complete(challenge, code), { user: 'mfa', expires_at: null, role }),
    },
    mfa: second.mfa,
    accounts: {
      create: (email) => read(() => ({ user: email.trim().toLowerCase(), verification_required: false })),
    },
    recovery: {
      requestReset: () => read(() => undefined),
      resetPassword: () => read(() => undefined),
      verifyEmail: () => read(() => undefined),
      resendVerification: () => read(() => undefined),
    },
    // The mock server is always set up; the wizard can still be tried at /setup (any 12-character code is right).
    setup: {
      status: () => read(() => ({ setup_required: true as const, code_verified: setupVerified, data_dir: '/data', data_dir_writable: true, data_dir_persistent: true, locked: [], license_required: false, connect_available: false, connected: null, suggested: setupVerified ? MOCK_SUGGESTED : null })),
      verifyCode: (code) => read(() => {
        if (code.replace(/[^A-Za-z0-9]/g, '').length !== 12) throw new ApiError('invalid_setup_code', 'That is not the setup code. It is printed in the server\'s log, and changes on every restart.', 422)
        setupVerified = true
        return { setup_required: true as const, code_verified: true, data_dir: '/data', data_dir_writable: true, data_dir_persistent: true, locked: [], license_required: false, connect_available: false, connected: null, suggested: MOCK_SUGGESTED }
      }),
      test: (connections) => read(() => ({
        redis: connections.redis.url || connections.redis.host ? { ok: true, message: 'Connected to Redis 7.4.1.' } : { ok: false, message: 'Enter the Redis host or URL.' },
        database: /^postgres(ql)?:\/\//.test(connections.database_url) ? { ok: true, message: 'Connected to PostgreSQL 16.4.' } : { ok: false, message: 'The PostgreSQL URL must start with postgres:// or postgresql://.' },
      })),
      complete: () => read(() => undefined),
      // The mock has no portal to connect to (`connect_available` is false).
      connect: () => read(() => { throw new ApiError('connect_unavailable', 'This build does not connect to JoobQ.', 404) }),
      // Nor a key to verify: the mock needs no licence.
      trial: () => read(() => { throw new ApiError('invalid_trial_key', 'That is not a JoobQ Pro trial key.', 422) }),
    },
    workflows: {
      list: (query) => read(() => features.list(query)),
      get: (id) => read(() => features.detail(id)),
      history: (id, afterSeq, limit) => read(() => features.history(id, afterSeq, limit) ?? world.history(id, afterSeq, limit)),
      start: (request) => command(() => features.startWith(request, () => world.startWorkflow(request, now()))),
      definitions: (query) => read(() => pageDefinitions(definitionNames, query)),
      signal: (id, name, payload) => command(() => (features.signalSynthetic(id, name, payload) ? undefined : world.signal(id, name, payload, now()))),
      query: (id, name) => read(() => (features.has(id) ? { workflow: features.detail(id).status } : name === 'steps' ? Object.fromEntries(world.getWorkflow(id).steps.map((s) => [s.id, s.status])) : { workflow: world.getWorkflow(id).status })),
      terminate: (id, reason) => command(() => (features.closeSynthetic(id, 'terminate') ? undefined : world.terminate(id, reason, now()))),
      cancel: (id, reason) => command(() => (features.closeSynthetic(id, 'cancel') ? undefined : world.cancel(id, reason, now()))),
      retryStep: (id, stepId) => command(() => world.retryStep(id, stepId, now())),
      redrive: (id) => command(() => (features.has(id) ? features.redrive(id) : world.redriveWorkflow(id, now()))),
      bulk: (request) => command(() => bulkWorkflows(world, request, now())),
      upsertAttributes: (id, change) => command(() => features.upsert(id, change)),
      runs: (id) => read(() => features.runs(id)),
      continueAsNew: (id, input) => command(() => features.continueAsNew(id, input)),
      replay: (id) => command(() => features.replay(id)),
      migrate: (id, request) => command(() => features.migrate(id, request, role)),
      update: (id, name, request) => command(() => features.update(id, name, request)),
      updateStatus: (id, updateId) => read(() => features.updateStatus(id, updateId)),
      cancelScope: (id, scope, reason) => command(() => features.cancelScope(id, scope, reason, role)),
      repin: (id, request) => command(() => builds.repinRun(id, request, role)),
    },
    workflowAttributes: {
      list: () => read(() => features.catalog()),
      register: (name, type) => command(() => features.register(name, type)),
    },
    workflowSchedules: {
      list: () => read(() => workflowSchedules.list()),
      get: (id) => read(() => workflowSchedules.get(id)),
      create: (input) => command(() => workflowSchedules.create(input)),
      update: (id, input) => command(() => workflowSchedules.update(id, input)),
      remove: (id) => command(() => workflowSchedules.remove(id)),
      pause: (id) => command(() => workflowSchedules.setPaused(id, true)),
      resume: (id) => command(() => workflowSchedules.setPaused(id, false)),
      trigger: (id, overlap) => command(() => workflowSchedules.trigger(id, overlap)),
      backfill: (id, request) => command(() => workflowSchedules.backfill(id, request)),
      scheduler: () => read(() => workflowSchedules.scheduler()),
    },
    workflowRetention: { get: () => read(() => ({ ...features.retention(), archive: archive.status() })) },
    workflowBuilds: {
      list: (workflow) => read(() => builds.list(workflow)),
      pinned: () => read(() => builds.pinned()),
      promote: (build, workflow) => command(() => builds.promote(build, workflow, role)),
      retire: (build, force) => command(() => builds.retire(build, force === true, role)),
      repin: (build, request) => command(() => builds.repin(build, request, role)),
    },
    workflowArchive: {
      list: (cursor, limit) => read(() => archive.list(cursor, limit)),
      get: (id, afterSeq, limit) => read(() => archive.get(id, afterSeq, limit)),
      replay: (id) => command(() => archive.replay(id, role)),
    },
    queues: {
      list: () => read(() => world.listQueues()),
      pause: (name) => command(() => world.setPaused(name, true, now())),
      resume: (name) => command(() => world.setPaused(name, false, now())),
      clear: (name) => command(() => world.clearQueue(name)),
      setConcurrency: (name, concurrency) => command(() => world.setConcurrency(name, concurrency, now())),
      setThrottle: (name, limit, periodMs) => command(() => (operator(), world.setThrottle(name, limit, periodMs, now()))),
      clearThrottle: (name) => command(() => (operator(), world.clearThrottle(name, now()))),
    },
    dlq: {
      list: (query) => read(() => world.listDlq(query)),
      redrive: (jids) => command(() => world.redrive(jids, now())),
      purge: (target) => command(() => world.purge(target)),
    },
    jobs: {
      list: (query) => read(() => jobs.list(query)),
      get: (jid) => read(() => jobs.get(jid)),
      retry: (target, jids) => command(() => jobs.retry(target, jids)),
      delete: (target, jids) => command(() => jobs.delete(target, jids)),
    },
    workers: { list: () => read(() => world.listWorkers()) },
    alerts: {
      overview: () => read(() => alerts.overview(now())),
      options: () => read(() => alerts.options()),
      rules: () => read(() => alerts.listRules()),
      createRule: (rule) => command(() => alerts.createRule(rule, now())),
      setRuleEnabled: (id, enabled) => command(() => alerts.setRuleEnabled(id, enabled)),
      deleteRule: (id) => command(() => alerts.deleteRule(id)),
      acknowledge: (alertId) => command(() => alerts.acknowledge(alertId, 'demo', now())),
    },
    notificationChannels: {
      list: () => read(() => alerts.listChannels()),
      create: (input) => command(() => alerts.createChannel(input)),
      update: (id, input) => command(() => alerts.updateChannel(id, input)),
      remove: (id) => command(() => alerts.removeChannel(id)),
      test: (id) => command(() => alerts.testChannel(id)),
    },
    admin: createMockAdmin(now, jitter),
    settings: {
      list: () => read(() => (adminOnly(), settings.list())),
      update: (change, confirm) => read(() => (adminOnly(), settings.update(change, confirm))),
      test: (kind, values, to) => read(() => (adminOnly(), settings.test(kind, values, to))),
      restart: () => read(() => (adminOnly(), settings.restart())),
      licence: () => read(() => (adminOnly(), settings.licence())),
      disconnect: () => read(() => (adminOnly(), settings.disconnect())),
      reconnect: () => read(() => (adminOnly(), settings.reconnect())),
      reconnectStatus: () => read(() => (adminOnly(), settings.reconnectStatus())),
    },
    workerJoin: {
      list: () => read(() => (adminOnly(), workerJoin.list())),
      create: (token) => read(() => (adminOnly(), workerJoin.create(token))),
      revoke: (id) => read(() => (adminOnly(), workerJoin.revoke(id))),
    },
    schedules: {
      list: () => read(() => schedules.list()),
      pause: (id) => command(() => schedules.pause(id)),
      resume: (id) => command(() => schedules.resume(id)),
      run: (id) => command(() => schedules.run(id)),
    },
    telemetry: { summary: (window: RangeKey, queue?: string) => read(() => summary(window, now(), world.kpis(now()), queue, world.listQueues().map((q) => q.name))) },
    stream: () => new MockTransport(world),
    triggerTestWorkflow: () => command(() => world.startWorkflow({ name: 'user-onboarding', input: { source: 'quick-action' } }, now())),
  }
}
