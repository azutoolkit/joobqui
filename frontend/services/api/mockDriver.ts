import { ALL_FEATURES_ON, ApiError, type Capabilities, type Role } from '~/types/api'
import type { RangeKey } from '~/types/telemetry'
import { MockAlerts } from '~/mock/alerts'
import { createMockAdmin } from '~/mock/admin'
import { createMockMfa } from '~/mock/mfa'
import { MockTransport } from '~/mock/transport'
import { summary } from '~/mock/telemetry'
import { MockJobs } from '~/mock/jobs'
import { MockWorld } from '~/mock/world'
import { bulkWorkflows } from '~/mock/bulkWorkflows'
import { MockSchedules } from '~/mock/schedules'
import type { JoobqApi } from './contract'

export interface MockOptions {
  seed?: number
  /** Simulated round-trip time range in ms. */
  latencyMs?: [number, number]
  /** Probability that a command (not a read) fails, to exercise rollback paths. */
  failureRate?: number
  /** The role the signed-in mock user has (default admin), to try the read-only console. */
  role?: Role
  now?: () => number
}

const CAPABILITIES: Capabilities = {
  api_version: 1,
  versions: { joobq: '0.4.2', joobq_pro: '0.2.0', joobqui: 'mock' },
  sign_up: 'open',
  features: ALL_FEATURES_ON,
  limits: { max_page: 200, max_payload_bytes: 262_144 },
}

/** A complete in-browser backend: the console runs against it with no server at all. */
export function createMockDriver(options: MockOptions = {}): JoobqApi & { world: MockWorld } {
  const { seed = 42, latencyMs = [60, 220], failureRate = 0.03, role = 'admin', now = Date.now } = options
  const world = new MockWorld(seed, now())
  const alerts = new MockAlerts(now())
  const jobs = new MockJobs(world, seed)
  const schedules = new MockSchedules(now)
  const jitter = () => new Promise<void>((resolve) => setTimeout(resolve, latencyMs[0] + Math.random() * (latencyMs[1] - latencyMs[0])))

  const second = createMockMfa(() => jitter(), () => false)

  async function read<T>(fn: () => T): Promise<T> {
    await jitter()
    return fn()
  }

  async function command<T>(fn: () => T): Promise<T> {
    await jitter()
    if (Math.random() < failureRate) throw new ApiError('unavailable', 'Simulated failure (mock mode): the request did not go through.', 503)
    return fn()
  }

  return {
    mode: 'mock',
    world,
    capabilities: () => read(() => CAPABILITIES),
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
    workflows: {
      list: (query) => read(() => world.listWorkflows(query)),
      get: (id) => read(() => world.getWorkflow(id)),
      history: (id, afterSeq, limit) => read(() => world.history(id, afterSeq, limit)),
      start: (request) => command(() => world.startWorkflow(request, now())),
      signal: (id, name, payload) => command(() => world.signal(id, name, payload, now())),
      query: (id, name) => read(() => (name === 'steps' ? Object.fromEntries(world.getWorkflow(id).steps.map((s) => [s.id, s.status])) : { workflow: world.getWorkflow(id).status })),
      terminate: (id, reason) => command(() => world.terminate(id, reason, now())),
      cancel: (id, reason) => command(() => world.cancel(id, reason, now())),
      retryStep: (id, stepId) => command(() => world.retryStep(id, stepId, now())),
      redrive: (id) => command(() => world.redriveWorkflow(id, now())),
      bulk: (request) => command(() => bulkWorkflows(world, request, now())),
    },
    queues: {
      list: () => read(() => world.listQueues()),
      pause: (name) => command(() => world.setPaused(name, true, now())),
      resume: (name) => command(() => world.setPaused(name, false, now())),
      clear: (name) => command(() => world.clearQueue(name)),
      setConcurrency: (name, concurrency) => command(() => world.setConcurrency(name, concurrency, now())),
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
