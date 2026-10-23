import type { ApiToken, AuditEvent, CreatedToken, Member } from '~/types/admin'
import { auditExportUrl, auditQuery } from '~/utils/audit'
import type { Capabilities, Page, SessionInfo } from '~/types/api'
import type { BulkOutcome, DlqEntry, QueueInfo } from '~/types/queue'
import type { RangeKey, TelemetrySummary } from '~/types/telemetry'
import type { HistoryEvent, WorkflowDetail, WorkflowSummary } from '~/types/workflow'
import type { WorkerNode } from '~/types/worker'
import type { JoobqApi, RealtimeTransport } from './contract'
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
    },
    accounts: {
      create: (email, username, password, invite) => post('/accounts', { email, username, password, ...(invite ? { invite } : {}) }),
    },
    workflows: {
      list: (q = {}) => http<Page<WorkflowSummary>>('GET', v1('/workflows'), { query: { ...q } }),
      get: (id) => http<WorkflowDetail>('GET', v1(`/workflows/${enc(id)}`)),
      history: (id, afterSeq = 0, limit = 500) =>
        http<{ items: HistoryEvent[] }>('GET', v1(`/workflows/${enc(id)}/history`), { query: { after_seq: afterSeq, limit } }).then((r) => r.items),
      start: (request) => post<WorkflowSummary>('/workflows', request),
      signal: (id, name, payload) => post(`/workflows/${enc(id)}/signal`, { name, payload }),
      query: (id, name) => post<{ result: unknown }>(`/workflows/${enc(id)}/query`, { name }).then((r) => r.result),
      terminate: (id, reason) => post(`/workflows/${enc(id)}/terminate`, { reason }),
      cancel: (id, reason) => post(`/workflows/${enc(id)}/cancel`, { reason }),
      retryStep: (id, stepId) => post(`/workflows/${enc(id)}/steps/${enc(stepId)}/retry`),
      redrive: (id) => post<WorkflowSummary>(`/workflows/${enc(id)}/redrive`),
    },
    queues: {
      list: () => http<{ items: QueueInfo[] }>('GET', v1('/queues')).then((r) => r.items),
      pause: (name) => post(`/queues/${enc(name)}/pause`),
      resume: (name) => post(`/queues/${enc(name)}/resume`),
      clear: (name) => post(`/queues/${enc(name)}/clear`),
      setConcurrency: (name, concurrency) => http<void>('PUT', v1(`/queues/${enc(name)}/concurrency`), { body: { concurrency } }),
    },
    dlq: {
      list: (q = {}) => http<Page<DlqEntry>>('GET', v1('/dlq'), { query: { ...q } }),
      redrive: (jids) => post<BulkOutcome>('/dlq/redrive', { jids }),
      purge: (target) => post<BulkOutcome>('/dlq/purge', target),
    },
    workers: { list: () => http<{ items: WorkerNode[] }>('GET', v1('/workers')).then((r) => r.items) },
    admin: {
      audit: {
        list: (filter = {}) => http<Page<AuditEvent>>('GET', v1('/audit'), { query: auditQuery(filter) }),
        exportUrl: auditExportUrl,
      },
      users: {
        list: (cursor) => http<Page<Member>>('GET', v1('/users'), { query: { cursor } }),
        setRole: (id, role) => http<Member>('PUT', v1(`/users/${id}`), { body: { role } }),
        setActive: (id, active) => http<Member>('PUT', v1(`/users/${id}`), { body: { active } }),
      },
      tokens: {
        list: (cursor) => http<Page<ApiToken>>('GET', v1('/tokens'), { query: { cursor } }),
        create: (token) => post<CreatedToken>('/tokens', token),
        revoke: (id) => http<ApiToken>('DELETE', v1(`/tokens/${id}`)),
      },
    },
    telemetry: { summary: (window: RangeKey, queue?: string) => http<TelemetrySummary>('GET', v1('/telemetry/summary'), { query: { window, queue } }) },
    stream,
    triggerTestWorkflow: () => post<WorkflowSummary>('/workflows', { name: 'smoke-test', input: { source: 'quick-action' } }),
  }
}
