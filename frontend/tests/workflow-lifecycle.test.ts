import { describe, expect, it } from 'vitest'
import { ApiError } from '~/types/api'
import type { ReplayResult, RunInfo } from '~/types/workflowFeatures'
import {
  isConflict, migrationDiverged, newUpdateId, nextRun, pollDelay, previousRun, rejectionText, replayVerdict, runPosition, successorOf, validateUpdateId, validateUpdateWait,
} from '~/utils/workflowLifecycle'

const chain: RunInfo[] = [
  { id: 'a', run: 1, status: 'continued_as_new', started_at: 1, closed_at: 2, current: false },
  { id: 'a--r2', run: 2, status: 'continued_as_new', started_at: 2, closed_at: 3, current: false },
  { id: 'a--r3', run: 3, status: 'running', started_at: 3, closed_at: null, current: true },
]

describe('update ids and waits', () => {
  it('generates ids the API accepts, different each time', () => {
    const ids = new Set(Array.from({ length: 50 }, () => newUpdateId()))
    expect(ids.size).toBe(50)
    for (const id of ids) expect(validateUpdateId(id)).toBeNull()
  })

  it('checks id and wait the way the API does', () => {
    expect(validateUpdateId('ok_id-1')).toBeNull()
    expect(validateUpdateId('')).not.toBeNull()
    expect(validateUpdateId('has space')).not.toBeNull()
    expect(validateUpdateId('x'.repeat(65))).not.toBeNull()
    expect(validateUpdateWait(100)).toBeNull()
    expect(validateUpdateWait(30000)).toBeNull()
    expect(validateUpdateWait(99)).not.toBeNull()
    expect(validateUpdateWait(30001)).not.toBeNull()
    expect(validateUpdateWait(1.5)).not.toBeNull()
  })

  it('asks again about an accepted update with growing, capped delays', () => {
    expect([0, 1, 2, 10].map((n) => pollDelay(n))).toEqual([1000, 2000, 3000, 5000])
  })

  it('explains each rejection reason', () => {
    expect(rejectionText('validation_failed')).toMatch(/validator/)
    expect(rejectionText('unknown_validator')).toMatch(/did not register/)
    expect(rejectionText('workflow_closed')).toMatch(/finished/)
    expect(rejectionText('something_new')).toBe('Rejected (something_new).')
  })
})

describe('replay and migration', () => {
  const ok: ReplayResult = { ok: true, events: 12, status: 'running', divergence: null }
  const diverged: ReplayResult = {
    ok: false, events: 12, status: 'running',
    divergence: { index: 6, seq: 7, kind: 'mismatch', reason: 'differs', recorded: null, expected: null },
  }

  it('words the verdict', () => {
    expect(replayVerdict(ok)).toMatch(/12 events.*without a difference/)
    expect(replayVerdict({ ...ok, events: 1 })).toMatch(/1 event /)
    expect(replayVerdict(diverged)).toMatch(/event 7.*decided differently/)
  })

  it('knows when a migration was refused for a divergence (and so needs force)', () => {
    expect(migrationDiverged({ migrated: false, replay: diverged })).toBe(true)
    expect(migrationDiverged({ migrated: false, replay: ok })).toBe(false) // already current or finished
    expect(migrationDiverged({ migrated: true, replay: diverged })).toBe(false) // forced
  })
})

describe('runs of a chain', () => {
  it('says which run this is and finds the neighbours', () => {
    expect(runPosition(2, chain)).toBe('Run 2 of 3')
    expect(runPosition(undefined, chain)).toBeNull()
    expect(runPosition(1, [])).toBeNull()
    expect(previousRun(chain, 'a--r2')?.id).toBe('a')
    expect(previousRun(chain, 'a')).toBeUndefined()
    expect(nextRun(chain, 'a--r2')?.id).toBe('a--r3')
    expect(nextRun(chain, 'a--r3')).toBeUndefined()
    expect(nextRun(chain, 'elsewhere')).toBeUndefined()
  })

  it('finds the successor named by a 409 on a continued run, falling back to the detail', () => {
    expect(successorOf(new ApiError('conflict', 'x', 409, { successor: 'a--r2' }))).toBe('a--r2')
    expect(successorOf(new ApiError('conflict', 'Workflow continued as a new run (job-7f3a); act on that one', 409))).toBe('job-7f3a')
    expect(successorOf(new ApiError('conflict', 'run a continued as new; act on a--r2', 409))).toBe('a--r2')
    expect(successorOf(new ApiError('conflict', 'nothing named', 409), { continued_to: 'a--r9' })).toBe('a--r9')
    expect(successorOf(new ApiError('conflict', 'nothing named', 409))).toBeNull()
    expect(successorOf(new Error('boom'), { continued_to: 'a--r2' })).toBe('a--r2')
    expect(isConflict(new ApiError('conflict', 'x', 409))).toBe(true)
    expect(isConflict(new ApiError('invalid', 'x', 422))).toBe(false)
  })
})
