/** A configured recurring or cron job, as `GET /schedules` returns it (see docs/api-contract.md). */
export interface ScheduleRun {
  /** RFC 3339, UTC. */
  at: string
  job_id: string
  /** `schedule` (the runner fired it) or `manual` (an operator ran it now). */
  trigger: 'schedule' | 'manual'
  by: string | null
}

export interface Schedule {
  id: string
  name: string
  kind: 'cron' | 'interval'
  /** The cron pattern, or the interval in words ("every 5 minutes"). */
  expression: string
  /** IANA zone the pattern is read in. */
  timezone: string
  job_class: string
  /** Where the job lands; null when the schedule cannot run. */
  queue: string | null
  args: Record<string, unknown>
  paused: boolean
  paused_by: { by: string; at: string } | null
  /** RFC 3339 with the offset of `timezone`; listed while paused too (those runs are skipped). */
  next_runs: string[]
  last_run: ScheduleRun | null
  /** Why the schedule cannot run (bad pattern, unknown zone, job class not registered). */
  problem: string | null
}

export interface ScheduleRunResult {
  job_id: string
  queue: string
  schedule: Schedule
}
