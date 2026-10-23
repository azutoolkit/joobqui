import { ApiError } from '~/types/api'
import type { Schedule, ScheduleRunResult } from '~/types/schedule'

const MINUTE = 60_000
const DAY = 24 * 60 * MINUTE
const NEXT_RUNS = 5

interface Seed {
  id: string
  kind: Schedule['kind']
  expression: string
  timezone: string
  job_class: string
  queue: string
  /** Interval length, or for cron the time of day (UTC ms since midnight). */
  every: number
}

const SEEDS: Seed[] = [
  { id: 'emailjob-3f9a1c20', kind: 'interval', expression: 'every 5 minutes', timezone: 'UTC', job_class: 'EmailJob', queue: 'email', every: 5 * MINUTE },
  { id: 'testjob-91be44d7', kind: 'cron', expression: '0 9 * * *', timezone: 'UTC', job_class: 'TestJob', queue: 'test', every: 9 * 60 * MINUTE },
  { id: 'failjob-c07d5b12', kind: 'interval', expression: 'every hour', timezone: 'UTC', job_class: 'FailJob', queue: 'fail', every: 60 * MINUTE },
]

/** In-memory schedules for the mock backend; cron entries here are daily at a fixed UTC time, which is enough to exercise the page. */
export class MockSchedules {
  private paused = new Map<string, { by: string; at: string }>()
  private last = new Map<string, Schedule['last_run']>()
  private jobs = 0

  constructor(private now: () => number) {}

  list(): Schedule[] {
    return SEEDS.map((seed) => this.view(seed))
  }

  pause(id: string): Schedule {
    const seed = this.find(id)
    if (!this.paused.has(id)) this.paused.set(id, { by: 'demo', at: new Date(this.now()).toISOString() })
    return this.view(seed)
  }

  resume(id: string): Schedule {
    const seed = this.find(id)
    this.paused.delete(id)
    return this.view(seed)
  }

  run(id: string): ScheduleRunResult {
    const seed = this.find(id)
    const job_id = `mock-job-${++this.jobs}`
    this.last.set(id, { at: new Date(this.now()).toISOString(), job_id, trigger: 'manual', by: 'demo' })
    return { job_id, queue: seed.queue, schedule: this.view(seed) }
  }

  private find(id: string): Seed {
    const seed = SEEDS.find((s) => s.id === id)
    if (!seed) throw new ApiError('not_found', `Schedule "${id}" does not exist`, 404)
    return seed
  }

  private view(seed: Seed): Schedule {
    const now = this.now()
    const period = seed.kind === 'cron' ? DAY : seed.every
    const offset = seed.kind === 'cron' ? seed.every : 0
    const first = Math.floor((now - offset) / period) * period + offset + period
    return {
      id: seed.id, name: seed.job_class, kind: seed.kind, expression: seed.expression, timezone: seed.timezone,
      job_class: seed.job_class, queue: seed.queue, args: {}, paused: this.paused.has(seed.id),
      paused_by: this.paused.get(seed.id) ?? null,
      next_runs: Array.from({ length: NEXT_RUNS }, (_, i) => new Date(first + i * period).toISOString().replace('.000Z', '+00:00')),
      last_run: this.last.get(seed.id) ?? null, problem: null,
    }
  }
}
