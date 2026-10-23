import { ApiError } from '~/types/api'
import type { JobInfo, JobListQuery, JobOutcome, JobPage, JobState, JobTarget } from '~/types/job'
import { Prng } from '~/utils/prng'
import type { MockWorld } from './world'

const MAX_SEARCH = 20_000

/** Individual jobs for the mock backend: made up once per queue, then retried and deleted like the real thing. */
export class MockJobs {
  private jobs: JobInfo[] | null = null

  constructor(private readonly world: MockWorld, private readonly seed = 42) {}

  list(query: JobListQuery): JobPage {
    if (query.state === 'waiting' && !query.queue) throw new ApiError('invalid_request', 'queue is required for waiting jobs', 422)
    const rows = this.all().filter((j) => j.state === query.state && (!query.queue || j.queue === query.queue))
    const start = query.cursor ? Number(query.cursor) : 0
    const limit = query.limit ?? 50
    const end = start + limit
    return { items: rows.slice(start, end), next_cursor: end < rows.length ? String(end) : null, total: query.state === 'retrying' ? null : rows.length, truncated: false }
  }

  get(jid: string): JobInfo {
    const found = this.all().find((j) => j.jid === jid) ?? this.dead().find((j) => j.jid === jid)
    if (!found) throw new ApiError('not_found', `No job with jid ${jid}`, 404, { searched_all: true, limit: MAX_SEARCH })
    return found
  }

  retry(target: JobTarget, jids: string[]): JobOutcome {
    if (target.state === 'dead') {
      const o = this.world.redrive(jids, Date.now())
      return { succeeded: o.succeeded, missing: o.missing, unsupported: o.unredrivable, conflicted: o.conflicted, unsearched: [] }
    }
    return this.act(target, jids, (job, outcome) => {
      if (job.state === 'delayed' || job.state === 'retrying') {
        Object.assign(job, { state: 'waiting' as JobState, status: 'Enqueued', scheduled_at: null })
        outcome.succeeded += 1
      } else outcome.unsupported.push(job.jid)
    })
  }

  delete(target: JobTarget, jids: string[]): JobOutcome {
    if (target.state === 'dead') {
      const o = this.world.purge({ jids })
      return { succeeded: o.succeeded, missing: o.missing, unsupported: [], conflicted: [], unsearched: [] }
    }
    return this.act(target, jids, (job, outcome) => {
      // A processing job is held by a worker, which would put it back: it is not deleted from here.
      if (job.state === 'processing') return void outcome.unsupported.push(job.jid)
      this.jobs = this.all().filter((j) => j !== job)
      outcome.succeeded += 1
    })
  }

  private act(target: JobTarget, jids: string[], each: (job: JobInfo, outcome: JobOutcome) => void): JobOutcome {
    const outcome: JobOutcome = { succeeded: 0, missing: [], unsupported: [], conflicted: [], unsearched: [] }
    for (const jid of new Set(jids)) {
      const job = this.all().find((j) => j.jid === jid && j.state === target.state && (!target.queue || j.queue === target.queue))
      job ? each(job, outcome) : outcome.missing.push(jid)
    }
    return outcome
  }

  private dead(): JobInfo[] {
    return this.world.listDlq({ limit: 1000 }).items.map((e) => ({
      jid: e.jid, queue: e.queue, state: 'dead' as const, status: 'Dead', retries: 0, max_retries: 3, expires: null, scheduled_at: null,
      error: e.error, size: JSON.stringify(e.job).length, truncated: false, job: e.job,
    }))
  }

  private all(): JobInfo[] {
    return (this.jobs ??= this.make())
  }

  private make(): JobInfo[] {
    const prng = new Prng(this.seed + 7)
    const now = Date.now()
    const rows: JobInfo[] = []
    let n = 0
    const job = (queue: string, state: JobState, extra: Partial<JobInfo> = {}): JobInfo => {
      const jid = `${this.seed.toString(16).padStart(8, '0')}-0000-4000-8000-${(++n).toString(16).padStart(12, '0')}`
      const retries = state === 'retrying' ? prng.int(1, 2) : 0
      const payload = { jid, queue, status: state === 'retrying' ? 'Retrying' : 'Enqueued', retries, max_retries: 3, args: { account_id: prng.int(1000, 9999), token: 'tok_live_demo_value' } }
      return { jid, queue, state, status: payload.status, retries, max_retries: 3, expires: now + 3_600_000, scheduled_at: null, error: null, size: JSON.stringify(payload).length, truncated: false, job: payload, ...extra }
    }
    for (const q of this.world.listQueues()) {
      for (let i = 0; i < Math.min(q.size, prng.int(8, 40)); i++) rows.push(job(q.name, 'waiting'))
      for (let i = 0; i < prng.int(0, 6); i++) rows.push(job(q.name, 'delayed', { scheduled_at: now + prng.int(5, 600) * 1000 }))
      for (let i = 0; i < prng.int(0, 4); i++) rows.push(job(q.name, 'retrying', { scheduled_at: now + prng.int(5, 120) * 1000, error: 'Redis command timed out after 2.0s' }))
      for (let i = 0; i < Math.min(q.processing, 3); i++) rows.push(job(q.name, 'processing'))
    }
    return rows
      .map((j, i) => ({ j, i }))
      .sort((a, b) => (a.j.scheduled_at ?? 0) - (b.j.scheduled_at ?? 0) || a.i - b.i)
      .map(({ j }) => j)
  }
}
