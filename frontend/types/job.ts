/** Where a job is. Dead jobs are managed on the dead-letters page (`/dlq`). */
export type JobState = 'waiting' | 'processing' | 'delayed' | 'retrying' | 'dead'

/** The states the job lists cover. */
export const LISTED_STATES = ['waiting', 'delayed', 'retrying', 'processing'] as const
export type ListedState = (typeof LISTED_STATES)[number]

export interface JobInfo {
  jid: string
  queue: string
  state: JobState
  /** The job's own status field as stored (for example "Enqueued" or "Retrying"). */
  status: string | null
  retries: number | null
  max_retries: number | null
  expires: number | null
  /** When a delayed or retrying job runs (ms since epoch). */
  scheduled_at: number | null
  error: string | null
  /** Stored size in bytes. */
  size: number
  /** True when the payload shown is shortened because it is large. */
  truncated: boolean
  job: unknown
}

export interface JobPage {
  items: JobInfo[]
  next_cursor: string | null
  /** The size of the whole list, when it is cheap to know (not for retrying). */
  total: number | null
  /** The server stopped reading at its limit before filling the page; `next_cursor` carries on from there. */
  truncated: boolean
}

export interface JobListQuery {
  state: ListedState
  /** Required for waiting jobs; filters processing ones. */
  queue?: string
  cursor?: string
  limit?: number
}

/** Names the place a bulk call acts on. */
export interface JobTarget {
  state: JobState
  /** Needed for waiting jobs; optional for processing ones. */
  queue?: string
}

/** What a bulk retry or delete did to each requested jid. */
export interface JobOutcome {
  succeeded: number
  missing: string[]
  /** Jobs that cannot be retried from their state (waiting, processing, or unreadable dead ones). */
  unsupported: string[]
  /** Jobs that changed while the call ran. */
  conflicted: string[]
  /** Jids the search gave up on at its limit: they may exist, so they are not "missing". */
  unsearched: string[]
}

export type ExportKind = 'queues' | 'dlq'
export type ExportFormat = 'csv' | 'json'
