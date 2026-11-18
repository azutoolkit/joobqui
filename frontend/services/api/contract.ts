import type { AlertItem, AlertOptions, AlertOverview, AlertRule, ChannelInput, ChannelTestResult, NewAlertRule, NotificationChannel } from '~/types/alert'
import type { ApiToken, AuditEvent, AuditFilter, CreatedToken, Member, NewToken } from '~/types/admin'
import type { AccountCreated, Capabilities, Page, Role, SessionInfo } from '~/types/api'
import type { MfaReset, MfaSetup, MfaStatus } from '~/types/security'
import type { ConnectionStatus, RealtimeEvent } from '~/types/events'
import type { ExportFormat, JobInfo, JobListQuery, JobOutcome, JobPage, JobTarget } from '~/types/job'
import type { BulkOutcome, DlqEntry, QueueInfo } from '~/types/queue'
import type { RangeKey, TelemetrySummary } from '~/types/telemetry'
import type { BulkWorkflowRequest, BulkWorkflowResult, HistoryEvent, StartWorkflowRequest, WorkflowDefinitionPage, WorkflowDefinitionQuery, WorkflowDetail, WorkflowStatus, WorkflowSummary } from '~/types/workflow'
import type { WorkerNode } from '~/types/worker'
import type { SetupConnections, SetupInput, SetupStatus, SetupTestResult } from '~/types/setup'
import type { Licence, Reconnect, SettingTest, SettingTestKind, SettingsChange, SettingsList } from '~/types/settings'
import type { CreatedWorkerJoinToken, NewWorkerJoinToken, WorkerJoinToken } from '~/types/workerJoin'
import type { Schedule, ScheduleRunResult } from '~/types/schedule'
import type {
  ArchiveItem, ArchivedRun, AttributeCatalog, AttributeDef, AttributeType, AttributeQuery, BackfillRequest, BackfillResult, BuildSets, MigrateRequest, MigrateResult, PinnedSet,
  PromoteResult, RepinRequest, RepinResult, ReplayResult, RunChain, RunRepinRequest, RunRepinResult, SchedulerStatus,
  TriggerResult, UpdateOutcome, UpdateRequest, UpsertAttributes, UpsertResult, WorkflowRetention, WorkflowSchedule, WorkflowScheduleInput,
} from '~/types/workflowFeatures'

export interface WorkflowListQuery extends AttributeQuery {
  status?: WorkflowStatus
  name?: string
  /** Case-insensitive substring of the workflow id or name. */
  search?: string
  /** A build id or a set id: only runs pinned there. Like `search` it looks at the newest 1000 runs, and it cannot be combined with attribute filters (422). */
  build?: string
  cursor?: string
  limit?: number
}

/** A page of runs; `matched` and `truncated` come only with attribute filters (the engine looks at most at `max_scan` candidates). */
export interface WorkflowPage extends Page<WorkflowSummary> {
  matched?: number
  truncated?: boolean
}

export interface DlqListQuery {
  queue?: string
  cursor?: string
  limit?: number
}

export type PurgeTarget = { jids: string[] } | { queue: string | null; all: true }

export interface WorkflowsApi {
  list(query?: WorkflowListQuery): Promise<WorkflowPage>
  get(id: string): Promise<WorkflowDetail>
  history(id: string, afterSeq?: number, limit?: number): Promise<HistoryEvent[]>
  start(request: StartWorkflowRequest): Promise<WorkflowSummary>
  /** The names `start` accepts (every workflow this server or a worker has registered), sorted: a search and a page of the matches. */
  definitions(query?: WorkflowDefinitionQuery): Promise<WorkflowDefinitionPage>
  signal(id: string, name: string, payload?: unknown): Promise<void>
  query(id: string, name: string): Promise<unknown>
  terminate(id: string, reason?: string): Promise<void>
  cancel(id: string, reason?: string): Promise<void>
  retryStep(id: string, stepId: string): Promise<void>
  /** Starts a new run with the same name and input as an unsuccessful one; returns the new run. */
  redrive(id: string): Promise<WorkflowSummary>
  /** Terminates, cancels, signals or re-drives many runs in one call (operator); `dry_run` only says which. */
  bulk(request: BulkWorkflowRequest): Promise<BulkWorkflowResult>
  /** Sets and removes search attributes of an open run (operator); after a continue-as-new the open run changes, `id` says which. */
  upsertAttributes(id: string, change: UpsertAttributes): Promise<UpsertResult>
  /** The chain the run belongs to, oldest first. */
  runs(id: string): Promise<RunChain>
  /** Closes the open run and starts the next with `input` (default: the current input); returns the new run (operator). */
  continueAsNew(id: string, input?: unknown): Promise<WorkflowSummary>
  /** Replays the history against the registered definition; changes nothing (operator). A divergence is `ok: false`, not an error. */
  replay(id: string): Promise<ReplayResult>
  /** Moves an open run to the latest definition after a clean replay (operator; `force` admin). */
  migrate(id: string, request: MigrateRequest): Promise<MigrateResult>
  /** Sends an update (operator). `accepted` means no answer came in time: ask again with `updateStatus`. */
  update(id: string, name: string, request: UpdateRequest): Promise<UpdateOutcome>
  updateStatus(id: string, updateId: string): Promise<UpdateOutcome>
  /** Cancels one cancellation scope of an open run (operator). `reason` is at most 500 characters and is masked server side. 404, 409 (nothing to cancel) or 422 `scope_not_cancellable` otherwise. */
  cancelScope(id: string, scope: string, reason?: string): Promise<void>
  /** Pins the open run to `build` (default: its workflow's default); admin. `cascade` also moves the children it waits for. */
  repin(id: string, request: RunRepinRequest): Promise<RunRepinResult>
}

/** Worker build ids: the compatibility sets, which build new runs start on, and moving pinned runs. */
export interface WorkflowBuildsApi {
  /** `workflow` is a workflow name or `*`; it decides which set is `current`. */
  list(workflow?: string): Promise<BuildSets>
  /** Only the sets that still hold open runs. */
  pinned(): Promise<{ items: PinnedSet[] }>
  /** Admin: new runs of `workflow` (or `*`) start on the set of `build`. */
  promote(build: string, workflow: string): Promise<PromoteResult>
  /** Admin, for good. `409 build_in_use` (details `{pinned, workflow}`) unless `force`. */
  retire(build: string, force?: boolean): Promise<void>
  /** Admin: moves up to `limit` open runs pinned to the build's set; call again while `remaining` is above 0. */
  repin(build: string, request: RepinRequest): Promise<RepinResult>
}

/** Runs retention exported to the archive before it deleted them. */
export interface WorkflowArchiveApi {
  list(cursor?: string, limit?: number): Promise<Page<ArchiveItem>>
  /** The final state and a page of events after `afterSeq`; `next_after_seq` continues. */
  get(id: string, afterSeq?: number, limit?: number): Promise<ArchivedRun>
  /** Operator. Like a live replay; `409 archive_redacted` for a redacted copy. */
  replay(id: string): Promise<ReplayResult>
}

/** The registered search-attribute names. */
export interface WorkflowAttributesApi {
  list(): Promise<AttributeCatalog>
  /** Admin. The type is final and there is no removal; the same name and type again is fine. */
  register(name: string, type: AttributeType): Promise<AttributeDef>
}

/** Recurring starts of a workflow (not the JoobQ schedules of SchedulesApi). */
export interface WorkflowSchedulesApi {
  list(cursor?: string): Promise<Page<WorkflowSchedule>>
  get(id: string): Promise<WorkflowSchedule>
  create(input: WorkflowScheduleInput): Promise<WorkflowSchedule>
  update(id: string, input: WorkflowScheduleInput): Promise<WorkflowSchedule>
  remove(id: string): Promise<void>
  pause(id: string): Promise<WorkflowSchedule>
  resume(id: string): Promise<WorkflowSchedule>
  trigger(id: string, overlap?: WorkflowSchedule['overlap']): Promise<TriggerResult>
  backfill(id: string, request: BackfillRequest): Promise<BackfillResult>
  /** Whether anything is firing schedules. */
  scheduler(): Promise<SchedulerStatus>
}

export interface QueuesApi {
  list(): Promise<QueueInfo[]>
  pause(name: string): Promise<void>
  resume(name: string): Promise<void>
  clear(name: string): Promise<void>
  setConcurrency(name: string, concurrency: number): Promise<void>
  /** Operator. At most `limit` (1..100000) claims per `periodMs` (1000..86400000), applied to SDK workers; 409 for a configured throttle. */
  setThrottle(name: string, limit: number, periodMs: number): Promise<void>
  /** Operator. Removes a console throttle; 409 for a configured one. */
  clearThrottle(name: string): Promise<void>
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

/** What only admins may use: the audit log, the people with accounts, and managed API tokens (the server answers 403 to anyone else). */
export interface AdminApi {
  audit: {
    list(filter?: AuditFilter): Promise<Page<AuditEvent>>
    /** A link that downloads everything the filter selects (up to the server's export limit). */
    exportUrl(filter: AuditFilter, format: ExportFormat): string
  }
  users: {
    list(cursor?: string): Promise<Page<Member>>
    /** Ends the account's sessions. Refused (409) for the last active admin. */
    setRole(id: number, role: Role): Promise<Member>
    /** Deactivating ends the account's sessions. Refused (409) for the last active admin. */
    setActive(id: number, active: boolean): Promise<Member>
    /** Removes the account's two-factor authentication (a lost phone) and ends its sessions; recorded as a critical action. */
    resetMfa(id: number): Promise<MfaReset>
  }
  tokens: {
    list(cursor?: string): Promise<Page<ApiToken>>
    /** The answer carries the token itself, once. */
    create(token: NewToken): Promise<CreatedToken>
    revoke(id: number): Promise<ApiToken>
  }
}

/** The self-hosted server's settings and licence (admins in a console session; capability `server_settings`). Never returns a secret. */
export interface ServerSettingsApi {
  list(): Promise<SettingsList>
  /** A partial change. 422 `invalid_settings` names each field in `details.fields`, and nothing is saved; connections are tested first, and a `DATABASE_URL` change needs `confirm`. */
  update(change: SettingsChange, confirm?: boolean): Promise<SettingsList>
  /** Tries a connection with unsaved values over the saved ones (5 s); a failure is `ok: false`. `smtp` sends a test message to `to`. */
  test(kind: SettingTestKind, values: SettingsChange, to?: string): Promise<SettingTest>
  /** Restarts the instance that answers (202), gracefully, to apply what waits for a restart. */
  restart(): Promise<void>
  licence(): Promise<Licence>
  /** Disables the server on the portal and removes its licence here. 409 with `details.force_available` when the portal no longer knows it: call again with `force`. */
  disconnect(force?: boolean): Promise<Licence>
  /** Starts a device-code connect; approve `user_code` on the portal, then poll `reconnectStatus` until it is no longer `pending`. */
  reconnect(): Promise<Reconnect>
  reconnectStatus(): Promise<Reconnect>
}

/** Join tokens of workers (Settings → Workers; admins in a console session; capability `worker_join`). Never returns a token but once. */
export interface WorkerJoinApi {
  list(): Promise<WorkerJoinToken[]>
  /** The answer carries the token itself, once. 409 when 50 are active already. */
  create(token: NewWorkerJoinToken): Promise<CreatedWorkerJoinToken>
  /** The workers using it stop at their next check, within about a minute and a half. */
  revoke(id: number): Promise<WorkerJoinToken>
}

export interface JobsApi {
  list(query: JobListQuery): Promise<JobPage>
  /** Looks a job up by jid wherever it is; rejects with `not_found` (details say whether the whole search finished). */
  get(jid: string): Promise<JobInfo>
  /** Delayed and retrying jobs run now; dead ones are re-driven; waiting and processing ones come back as `unsupported`. */
  retry(target: JobTarget, jids: string[]): Promise<JobOutcome>
  delete(target: JobTarget, jids: string[]): Promise<JobOutcome>
}

export interface SchedulesApi {
  list(): Promise<Schedule[]>
  /** A paused schedule skips its runs (they are not made up on resume). */
  pause(id: string): Promise<Schedule>
  resume(id: string): Promise<Schedule>
  /** Enqueues one job of the schedule now (rate limited: a refused call is `429 rate_limited`). */
  run(id: string): Promise<ScheduleRunResult>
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
    /** The second step of a sign-in: `login` rejected with `mfaRequired`; send its challenge with a code from the app or a recovery code. */
    completeMfa(challenge: string, code: string): Promise<SessionInfo>
  }
  /** Two-factor authentication (TOTP) of the signed-in account. Recovery codes are shown once, by `enable` and `regenerateRecoveryCodes`. */
  mfa: {
    status(): Promise<MfaStatus>
    /** A new secret to put into an authenticator app; does nothing until `enable` is given a code from the app. */
    setup(): Promise<MfaSetup>
    enable(code: string): Promise<string[]>
    /** Needs the password and a code (or a recovery code). Refused for a role that must have it. */
    disable(code: string, password: string): Promise<void>
    regenerateRecoveryCodes(code: string): Promise<string[]>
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
    verifyEmail(token: string, password: string): Promise<void>
    /** Mails a new confirmation link to an account that still waits for one; answers the same whether or not one does. */
    resendVerification(email: string): Promise<void>
  }
  /** The first-run wizard of a server that has no configuration yet (setup mode only; elsewhere the calls answer 404). */
  setup: {
    status(): Promise<SetupStatus>
    /** The one-time code from the server's log; a right one is remembered by this browser for 30 minutes. 422 `invalid_setup_code`, 429 after five tries a minute. */
    verifyCode(code: string): Promise<SetupStatus>
    /** Tries the connections without saving anything. */
    test(connections: SetupConnections): Promise<SetupTestResult>
    /** Tests again, saves, and restarts the server into normal mode (202). 422 `setup_invalid` names the fields to fix in `details`. */
    complete(input: SetupInput): Promise<void>
    /** "Sign in with JoobQ": asks the portal for a device code for `public_url` (a new one replaces a pending one) and answers the status with `connect` (the user code to approve on the portal). The server polls the portal itself; read `status()` until `connect.status` is no longer `pending`. 422 `invalid_public_url`; 502 with the portal's code when it refused. */
    connect(publicUrl: string): Promise<SetupStatus>
    /** Trial mode: takes the organization's 14-day trial Pro key in place of a licence. 422 `invalid_trial_key` (not a trial key of app.joobq.io) or `trial_key_expired`. */
    trial(key: string): Promise<SetupStatus>
  }
  workflows: WorkflowsApi
  workflowAttributes: WorkflowAttributesApi
  workflowSchedules: WorkflowSchedulesApi
  workflowRetention: { get(): Promise<WorkflowRetention> }
  workflowBuilds: WorkflowBuildsApi
  workflowArchive: WorkflowArchiveApi
  queues: QueuesApi
  dlq: DlqApi
  jobs: JobsApi
  workers: { list(): Promise<WorkerNode[]> }
  alerts: AlertsApi
  notificationChannels: NotificationChannelsApi
  admin: AdminApi
  settings: ServerSettingsApi
  workerJoin: WorkerJoinApi
  schedules: SchedulesApi
  telemetry: { summary(window: RangeKey, queue?: string): Promise<TelemetrySummary> }
  stream(): RealtimeTransport
  /** Enqueues a small test job so an operator can see the system react (live: POST /api/v1/test-job). */
  triggerTestWorkflow(): Promise<WorkflowSummary>
}
