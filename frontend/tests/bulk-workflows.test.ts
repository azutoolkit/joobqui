import { describe, expect, it } from 'vitest'
import { MockWorld } from '~/mock/world'
import { bulkWorkflows } from '~/mock/bulkWorkflows'
import { confirmText, summarizeBulk, toggleSelected } from '~/utils/bulkWorkflows'
import { ApiError } from '~/types/api'
import type { BulkWorkflowResult } from '~/types/workflow'

const NOW = 1_800_000_000_000
const world = () => new MockWorld(42, NOW)
const ids = (w: MockWorld, status: string) => w.listWorkflows({ status: status as never, limit: 200 }).items.map((x) => x.id)

describe('selection', () => {
  it('toggles an id and stops adding at the cap', () => {
    const one = toggleSelected(new Set(), 'a')
    expect([...one]).toEqual(['a'])
    expect([...toggleSelected(one, 'a')]).toEqual([])
    const full = toggleSelected(new Set(['a', 'b']), 'c', 2)
    expect([...full]).toEqual(['a', 'b'])
  })
})

describe('bulk texts', () => {
  const result = (over: Partial<BulkWorkflowResult>): BulkWorkflowResult => ({
    action: 'terminate', dry_run: false, matched: 5, truncated: false, ids: [], succeeded: 3, missing: [], conflicted: [], failed: [], unattempted: [], ...over,
  })

  it('names only what is not zero', () => {
    expect(summarizeBulk(result({}))).toBe('3 done')
    expect(summarizeBulk(result({ missing: ['x'], conflicted: [{ id: 'y', reason: 'r' }], unattempted: ['z'] }))).toBe('3 done, 1 missing, 1 not applicable, 1 not attempted (time ran out)')
  })

  it('asks with the count from the dry run', () => {
    expect(confirmText('terminate', null)).toContain('Checking')
    expect(confirmText('redrive', result({ matched: 1 }))).toBe('Re-drive 1 workflow?')
    expect(confirmText('cancel', result({ matched: 4, missing: ['q'] }))).toBe('Cancel 4 workflows? (1 no longer exist)')
  })
})

describe('mock bulk endpoint', () => {
  it('dry-runs without changing anything, and reports unknown ids', () => {
    const w = world()
    const running = ids(w, 'running').slice(0, 2)
    const result = bulkWorkflows(w, { action: 'terminate', ids: [...running, 'ghost'], dry_run: true }, NOW)
    expect(result.dry_run).toBe(true)
    expect(result.ids).toEqual(running)
    expect(result.missing).toEqual(['ghost'])
    expect(ids(w, 'running')).toEqual(expect.arrayContaining(running))
  })

  it('terminates, and reports finished runs as conflicted and unknown ones as missing', () => {
    const w = world()
    const [open] = ids(w, 'running')
    const [done] = ids(w, 'completed')
    const result = bulkWorkflows(w, { action: 'terminate', ids: [open!, done!, 'ghost'] }, NOW)
    expect(result.succeeded).toBe(1)
    expect(result.conflicted.map((c) => c.id)).toEqual([done])
    expect(result.missing).toEqual(['ghost'])
    expect(w.getWorkflow(open!).status).toBe('terminated')
  })

  it('selects by filter within the limit and says when it cut the list', () => {
    const w = world()
    const total = ids(w, 'completed').length
    const result = bulkWorkflows(w, { action: 'redrive', all_matching: true, status: 'completed', limit: 2, dry_run: true }, NOW)
    expect(result.matched).toBe(2)
    expect(result.truncated).toBe(total > 2)
  })

  it('refuses what the server refuses', () => {
    const w = world()
    const code = (request: Parameters<typeof bulkWorkflows>[1]) => {
      try {
        bulkWorkflows(w, request, NOW)
      } catch (e) {
        return e instanceof ApiError ? e.status : -1
      }
      return 0
    }
    expect(code({ action: 'terminate', all_matching: true, limit: 5 })).toBe(422)
    expect(code({ action: 'terminate', all_matching: true, status: 'running' })).toBe(422)
    expect(code({ action: 'terminate', all_matching: true, status: 'running', limit: 501 })).toBe(422)
    expect(code({ action: 'terminate', ids: Array.from({ length: 201 }, (_, i) => `i${i}`) })).toBe(422)
    expect(code({ action: 'terminate', ids: [] })).toBe(422)
    expect(code({ action: 'signal', ids: ['a'] })).toBe(422)
  })
})
