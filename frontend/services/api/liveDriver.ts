import type { AlertItem, AlertOptions, AlertOverview, AlertRule, ChannelTestResult, NotificationChannel } from '~/types/alert'
import type { ApiToken, AuditEvent, CreatedToken, Member } from '~/types/admin'
import { auditExportUrl, auditQuery } from '~/utils/audit'
import type { AccountCreated, Capabilities, Page, SessionInfo } from '~/types/api'
import type { MfaReset, MfaSetup, MfaStatus } from '~/types/security'
import type { JobInfo, JobOutcome, JobPage } from '~/types/job'
import type { BulkOutcome, DlqEntry, QueueInfo } from '~/types/queue'
import type { RangeKey, TelemetrySummary } from '~/types/telemetry'
import type { BulkWorkflowResult, HistoryEvent, WorkflowDefinitionPage, WorkflowDetail, WorkflowSummary } from '~/types/workflow'
import type { WorkerNode } from '~/types/worker'
import type { SetupStatus, SetupTestResult } from '~/types/setup'
import type { Licence, Reconnect, SettingTest, SettingsList } from '~/types/settings'
import type { CreatedWorkerJoinToken, WorkerJoinToken } from '~/types/workerJoin'
import type { Schedule, ScheduleRunResult } from '~/types/schedule'
import type {
  ArchiveItem, ArchivedRun, AttributeCatalog, AttributeDef, BackfillResult, BuildSets, MigrateResult, PinnedSet, PromoteResult, RepinResult, ReplayResult, RunChain, RunRepinResult,
  SchedulerStatus, TriggerResult, UpdateOutcome, UpsertResult, WorkflowRetention, WorkflowSchedule,
} from '~/types/workflowFeatures'
import type { JoobqApi, RealtimeTransport, WorkflowPage } from './contract'
import type { Http } from './http'

const v1 = (path: string) => `/api/v1${path}`
const enc = encodeURIComponent

/** The real backend: joobqui's /api/v1 (see docs/api-contract.md). */
export function createLiveDriver(http: Http, stream: () => RealtimeTransport): JoobqApi {
  const post = <T = void>(path: string, body?: unknown) => http<T>('POST', v1(path), { body })

  return {
    mode: 'live',
    capabilities: () => http<Capabilities>('GET', v1('/capabilities')),
    session: {
      current: () => http<SessionInfo>('GET', v1('/session')),
      // The role is read from the session itself, so it is the one the server will enforce.
      login: async (user, password) => {
        await post('/session', { user, password })
        return http<SessionInfo>('GET', v1('/session'))
      },
      logout: () => http<void>('DELETE', v1('/session')),
      completeMfa: async (challenge, code) => {
        await post('/session/mfa', { challenge, code })
        return http<SessionInfo>('GET', v1('/session'))
      },
    },
    mfa: {
      status: () => http<MfaStatus>('GET', v1('/mfa')),
      setup: () => post<MfaSetup>('/mfa/setup'),
      enable: (code) => post<{ recovery_codes: string[] }>('/mfa/enable', { code }).then((r) => r.recovery_codes),
      disable: (code, password) => post('/mfa/disable', { code, password }),
      regenerateRecoveryCodes: (code) => post<{ recovery_codes: string[] }>('/mfa/recovery-codes', { code }).then((r) => r.recovery_codes),
    },
    accounts: {
      create: (email, username, password, invite) => post<AccountCreated>('/accounts', { email, username, password, ...(invite ? { invite } : {}) }),
    },
    recovery: {
      requestReset: (email) => post('/password/forgot', { email }),
      resetPassword: (token, password) => post('/password/reset', { token, password }),
      verifyEmail: (token, password) => post('/email/verify', { token, password }),
      resendVerification: (email) => post('/email/resend', { email }),
    },
    setup: {
      status: () => http<SetupStatus>('GET', v1('/setup')),
      verifyCode: (code) => post<SetupStatus>('/setup/code', { code }),
      test: (connections) => post<SetupTestResult>('/setup/test', connections),
      complete: (input) => post('/setup/complete', input),
      connect: (publicUrl) => post<SetupStatus>('/setup/connect', { public_url: publicUrl }),
      trial: (key) => post<SetupStatus>('/setup/trial', { key }),
    },
    workflows: {
      list: (q = {}) => http<WorkflowPage>('GET', v1('/workflows'), { query: { ...q } }),
      get: (id) => http<WorkflowDetail>('GET', v1(`/workflows/${enc(id)}`)),
      history: (id, afterSeq = 0, limit = 500) =>
        http<{ items: HistoryEvent[] }>('GET', v1(`/workflows/${enc(id)}/history`), { query: { after_seq: afterSeq, limit } }).then((r) => r.items),
      start: (request) => post<WorkflowSummary>('/workflows', request),
      definitions: (q = {}) => http<WorkflowDefinitionPage>('GET', v1('/workflow-definitions'), { query: { ...q } }),
      signal: (id, name, payload) => post(`/workflows/${enc(id)}/signal`, { name, payload }),
      query: (id, name) => post<{ result: unknown }>(`/workflows/${enc(id)}/query`, { name }).then((r) => r.result),
      terminate: (id, reason) => post(`/workflows/${enc(id)}/terminate`, { reason }),
      cancel: (id, reason) => post(`/workflows/${enc(id)}/cancel`, { reason }),
      retryStep: (id, stepId) => post(`/workflows/${enc(id)}/steps/${enc(stepId)}/retry`),
      redrive: (id) => post<WorkflowSummary>(`/workflows/${enc(id)}/redrive`),
      bulk: (request) => post<BulkWorkflowResult>('/workflows/bulk', request),
      upsertAttributes: (id, change) => post<UpsertResult>(`/workflows/${enc(id)}/attributes`, change),
      runs: (id) => http<RunChain>('GET', v1(`/workflows/${enc(id)}/runs`)),
      continueAsNew: (id, input) => post<WorkflowSummary>(`/workflows/${enc(id)}/continue-as-new`, input === undefined ? {} : { input }),
      replay: (id) => post<ReplayResult>(`/workflows/${enc(id)}/replay`),
      migrate: (id, request) => post<MigrateResult>(`/workflows/${enc(id)}/migrate`, request),
      update: (id, name, request) => post<UpdateOutcome>(`/workflows/${enc(id)}/updates/${enc(name)}`, request),
      updateStatus: (id, updateId) => http<UpdateOutcome>('GET', v1(`/workflows/${enc(id)}/updates/${enc(updateId)}`)),
      cancelScope: (id, scope, reason) => post(`/workflows/${enc(id)}/scopes/${enc(scope)}/cancel`, reason ? { reason } : {}),
      repin: (id, request) => post<RunRepinResult>(`/workflows/${enc(id)}/repin`, request),
    },
    workflowAttributes: {
      list: () => http<AttributeCatalog>('GET', v1('/workflow-attributes')),
      register: (name, type) => post<AttributeDef>('/workflow-attributes', { name, type }),
    },
    workflowSchedules: {
      list: (cursor) => http<Page<WorkflowSchedule>>('GET', v1('/workflow-schedules'), { query: { cursor, limit: 200 } }),
      get: (id) => http<WorkflowSchedule>('GET', v1(`/workflow-schedules/${enc(id)}`)),
      create: (input) => post<WorkflowSchedule>('/workflow-schedules', input),
      update: (id, input) => http<WorkflowSchedule>('PUT', v1(`/workflow-schedules/${enc(id)}`), { body: input }),
      remove: (id) => http<void>('DELETE', v1(`/workflow-schedules/${enc(id)}`)),
      pause: (id) => post<WorkflowSchedule>(`/workflow-schedules/${enc(id)}/pause`),
      resume: (id) => post<WorkflowSchedule>(`/workflow-schedules/${enc(id)}/resume`),
      trigger: (id, overlap) => post<TriggerResult>(`/workflow-schedules/${enc(id)}/trigger`, overlap ? { overlap } : {}),
      backfill: (id, request) => post<BackfillResult>(`/workflow-schedules/${enc(id)}/backfill`, request),
      scheduler: () => http<SchedulerStatus>('GET', v1('/workflow-scheduler')),
    },
    workflowRetention: { get: () => http<WorkflowRetention>('GET', v1('/workflow-retention')) },
    workflowBuilds: {
      list: (workflow) => http<BuildSets>('GET', v1('/workflow-builds'), { query: { workflow } }),
      pinned: () => http<{ items: PinnedSet[] }>('GET', v1('/workflow-builds/pinned')),
      promote: (build, workflow) => post<PromoteResult>(`/workflow-builds/${enc(build)}/promote`, { workflow }),
      retire: (build, force) => post(`/workflow-builds/${enc(build)}/retire`, force ? { force: true } : {}),
      repin: (build, request) => post<RepinResult>(`/workflow-builds/${enc(build)}/repin`, request),
    },
    workflowArchive: {
      list: (cursor, limit) => http<Page<ArchiveItem>>('GET', v1('/workflow-archive'), { query: { cursor, limit } }),
      get: (id, afterSeq, limit) => http<ArchivedRun>('GET', v1(`/workflow-archive/${enc(id)}`), { query: { after_seq: afterSeq, limit } }),
      replay: (id) => post<ReplayResult>(`/workflow-archive/${enc(id)}/replay`),
    },
    queues: {
      list: () => http<{ items: QueueInfo[] }>('GET', v1('/queues')).then((r) => r.items),
      pause: (name) => post(`/queues/${enc(name)}/pause`),
      resume: (name) => post(`/queues/${enc(name)}/resume`),
      clear: (name) => post(`/queues/${enc(name)}/clear`),
      setConcurrency: (name, concurrency) => http<void>('PUT', v1(`/queues/${enc(name)}/concurrency`), { body: { concurrency } }),
      setThrottle: (name, limit, periodMs) => http<void>('PUT', v1(`/queues/${enc(name)}/throttle`), { body: { limit, period_ms: periodMs } }),
      clearThrottle: (name) => http<void>('DELETE', v1(`/queues/${enc(name)}/throttle`)),
    },
    dlq: {
      list: (q = {}) => http<Page<DlqEntry>>('GET', v1('/dlq'), { query: { ...q } }),
      redrive: (jids) => post<BulkOutcome>('/dlq/redrive', { jids }),
      purge: (target) => post<BulkOutcome>('/dlq/purge', target),
    },
    jobs: {
      list: ({ state, queue, cursor, limit }) => http<JobPage>('GET', v1('/jobs'), { query: { state, queue, cursor, limit } }),
      get: (jid) => http<JobInfo>('GET', v1(`/jobs/${enc(jid)}`)),
      retry: ({ state, queue }, jids) => post<JobOutcome>('/jobs/retry', { state, queue, jids }),
      delete: ({ state, queue }, jids) => post<JobOutcome>('/jobs/delete', { state, queue, jids }),
    },
    workers: { list: () => http<{ items: WorkerNode[] }>('GET', v1('/workers')).then((r) => r.items) },
    alerts: {
      overview: () => http<AlertOverview>('GET', v1('/alerts')),
      options: () => http<AlertOptions>('GET', v1('/alerts/options')),
      rules: () => http<{ items: AlertRule[] }>('GET', v1('/alerts/rules')).then((r) => r.items),
      createRule: (rule) => post<AlertRule>('/alerts/rules', rule),
      setRuleEnabled: (id, enabled) => http<AlertRule>('PUT', v1(`/alerts/rules/${enc(id)}`), { body: { enabled } }),
      deleteRule: (id) => http<void>('DELETE', v1(`/alerts/rules/${enc(id)}`)),
      acknowledge: (alertId) => post<AlertItem>(`/alerts/${enc(alertId)}/acknowledge`),
    },
    notificationChannels: {
      list: () => http<{ items: NotificationChannel[] }>('GET', v1('/notification-channels')).then((r) => r.items),
      create: (input) => post<NotificationChannel>('/notification-channels', input),
      update: (id, input) => http<NotificationChannel>('PUT', v1(`/notification-channels/${id}`), { body: input }),
      remove: (id) => http<void>('DELETE', v1(`/notification-channels/${id}`)),
      test: (id) => post<ChannelTestResult>(`/notification-channels/${id}/test`),
    },
    admin: {
      audit: {
        list: (filter = {}) => http<Page<AuditEvent>>('GET', v1('/audit'), { query: auditQuery(filter) }),
        exportUrl: auditExportUrl,
      },
      users: {
        list: (cursor) => http<Page<Member>>('GET', v1('/users'), { query: { cursor } }),
        setRole: (id, role) => http<Member>('PUT', v1(`/users/${id}`), { body: { role } }),
        setActive: (id, active) => http<Member>('PUT', v1(`/users/${id}`), { body: { active } }),
        resetMfa: (id) => post<MfaReset>(`/users/${id}/mfa/reset`),
      },
      tokens: {
        list: (cursor) => http<Page<ApiToken>>('GET', v1('/tokens'), { query: { cursor } }),
        create: (token) => post<CreatedToken>('/tokens', token),
        revoke: (id) => http<ApiToken>('DELETE', v1(`/tokens/${id}`)),
      },
    },
    settings: {
      list: () => http<SettingsList>('GET', v1('/settings')),
      update: (change, confirm) => http<SettingsList>('PUT', v1('/settings'), { body: { values: change, ...(confirm ? { confirm: true } : {}) } }),
      test: (kind, values, to) => post<SettingTest>(`/settings/test/${kind}`, { values, ...(to ? { to } : {}) }),
      restart: () => post('/settings/restart'),
      licence: () => http<Licence>('GET', v1('/settings/licence')),
      disconnect: (force) => post<Licence>('/settings/licence/disconnect', force ? { force: true } : {}),
      reconnect: () => post<Reconnect>('/settings/licence/reconnect'),
      reconnectStatus: () => http<Reconnect>('GET', v1('/settings/licence/reconnect')),
    },
    workerJoin: {
      list: () => http<{ items: WorkerJoinToken[] }>('GET', v1('/worker-join-tokens')).then((r) => r.items),
      create: (token) => post<CreatedWorkerJoinToken>('/worker-join-tokens', token),
      revoke: (id) => post<WorkerJoinToken>(`/worker-join-tokens/${id}/revoke`),
    },
    schedules: {
      list: () => http<{ items: Schedule[] }>('GET', v1('/schedules')).then((r) => r.items),
      pause: (id) => post<Schedule>(`/schedules/${enc(id)}/pause`),
      resume: (id) => post<Schedule>(`/schedules/${enc(id)}/resume`),
      run: (id) => post<ScheduleRunResult>(`/schedules/${enc(id)}/run`),
    },
    telemetry: { summary: (window: RangeKey, queue?: string) => http<TelemetrySummary>('GET', v1('/telemetry/summary'), { query: { window, queue } }) },
    stream,
    triggerTestWorkflow: () => post<WorkflowSummary>('/workflows', { name: 'smoke-test', input: { source: 'quick-action' } }),
  }
}
