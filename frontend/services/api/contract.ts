import type { AccountCreated, Capabilities, Page, SessionInfo } from '~/types/api'
import type { ConnectionStatus, RealtimeEvent } from '~/types/events'
import type { BulkOutcome, DlqEntry, QueueInfo } from '~/types/queue'
import type { RangeKey, TelemetrySummary } from '~/types/telemetry'
import type { HistoryEvent, StartWorkflowRequest, WorkflowDetail, WorkflowStatus, WorkflowSummary } from '~/types/workflow'
import type { WorkerNode } from '~/types/worker'

export interface WorkflowListQuery {
  status?: WorkflowStatus
  name?: string
  /** Case-insensitive substring of the workflow id or name. */
  search?: string
  cursor?: string
  limit?: number
}

export interface DlqListQuery {
  queue?: string
  cursor?: string
  limit?: number
}

export type PurgeTarget = { jids: string[] } | { queue: string | null; all: true }

export interface WorkflowsApi {
  list(query?: WorkflowListQuery): Promise<Page<WorkflowSummary>>
  get(id: string): Promise<WorkflowDetail>
  history(id: string, afterSeq?: number, limit?: number): Promise<HistoryEvent[]>
  start(request: StartWorkflowRequest): Promise<WorkflowSummary>
  signal(id: string, name: string, payload?: unknown): Promise<void>
  query(id: string, name: string): Promise<unknown>
  terminate(id: string, reason?: string): Promise<void>
  cancel(id: string, reason?: string): Promise<void>
  retryStep(id: string, stepId: string): Promise<void>
  /** Starts a new run with the same name and input as an unsuccessful one; returns the new run. */
  redrive(id: string): Promise<WorkflowSummary>
}

export interface QueuesApi {
  list(): Promise<QueueInfo[]>
  pause(name: string): Promise<void>
  resume(name: string): Promise<void>
  clear(name: string): Promise<void>
  setConcurrency(name: string, concurrency: number): Promise<void>
}

export interface DlqApi {
  list(query?: DlqListQuery): Promise<Page<DlqEntry>>
  redrive(jids: string[]): Promise<BulkOutcome>
  purge(target: PurgeTarget): Promise<BulkOutcome>
}

/** A live feed of events. Drivers own reconnecting; callers only subscribe. */
export interface RealtimeTransport {
  readonly status: ConnectionStatus
  start(): void
  stop(): void
  onEvent(handler: (event: RealtimeEvent) => void): () => void
  onStatus(handler: (status: ConnectionStatus) => void): () => void
}

/** Everything the console needs from a backend; the mock and the live driver both implement it. */
export interface JoobqApi {
  readonly mode: 'mock' | 'live'
  capabilities(): Promise<Capabilities>
  session: {
    current(): Promise<SessionInfo>
    login(user: string, password: string): Promise<SessionInfo>
    logout(): Promise<void>
  }
  accounts: {
    /** Creates an account; it signs in afterwards like any other. `invite` is needed where sign-up is by invitation. */
    create(email: string, username: string, password: string, invite?: string): Promise<AccountCreated>
  }
  /** For people who cannot sign in: all three are public. The links in the emails carry the token in the URL fragment (`#token=`). */
  recovery: {
    /** Always succeeds the same way, whether or not an account has this email (an email follows only when one does). */
    requestReset(email: string): Promise<void>
    /** Sets a new password with the token from the link; it works once. Rejects (422) when the link is stale or the password is too weak. */
    resetPassword(token: string, password: string): Promise<void>
    /** Activates an account made while email verification is required. */
    verifyEmail(token: string): Promise<void>
  }
  workflows: WorkflowsApi
  queues: QueuesApi
  dlq: DlqApi
  workers: { list(): Promise<WorkerNode[]> }
  telemetry: { summary(window: RangeKey, queue?: string): Promise<TelemetrySummary> }
  stream(): RealtimeTransport
  /** Enqueues a small test job so an operator can see the system react (live: POST /api/v1/test-job). */
  triggerTestWorkflow(): Promise<WorkflowSummary>
}
