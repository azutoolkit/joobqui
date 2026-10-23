import type { AlertItem, AlertOptions, AlertOverview, AlertRule, ChannelInput, ChannelTestResult, NewAlertRule, NotificationChannel } from '~/types/alert'
import type { Capabilities, Page, SessionInfo } from '~/types/api'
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

export interface AlertsApi {
  overview(): Promise<AlertOverview>
  options(): Promise<AlertOptions>
  rules(): Promise<AlertRule[]>
  createRule(rule: NewAlertRule): Promise<AlertRule>
  setRuleEnabled(id: string, enabled: boolean): Promise<AlertRule>
  deleteRule(id: string): Promise<void>
  acknowledge(alertId: string): Promise<AlertItem>
}

/** Where alerts are sent. Admin only; no call ever returns a URL or key. */
export interface NotificationChannelsApi {
  list(): Promise<NotificationChannel[]>
  create(input: ChannelInput & { name: string; kind: NotificationChannel['kind'] }): Promise<NotificationChannel>
  update(id: number, input: ChannelInput): Promise<NotificationChannel>
  remove(id: number): Promise<void>
  /** Sends a sample alert once and reports how it went (a failed send is `ok: false`, not an error). */
  test(id: number): Promise<ChannelTestResult>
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
    create(email: string, username: string, password: string, invite?: string): Promise<void>
  }
  workflows: WorkflowsApi
  queues: QueuesApi
  dlq: DlqApi
  workers: { list(): Promise<WorkerNode[]> }
  alerts: AlertsApi
  notificationChannels: NotificationChannelsApi
  telemetry: { summary(window: RangeKey, queue?: string): Promise<TelemetrySummary> }
  stream(): RealtimeTransport
  /** Enqueues a small test job so an operator can see the system react (live: POST /api/v1/test-job). */
  triggerTestWorkflow(): Promise<WorkflowSummary>
}
