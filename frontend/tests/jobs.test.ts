import { beforeEach, describe, expect, it } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createMockDriver } from '~/services/api/mockDriver'
import { getApi, setApi } from '~/services/api/registry'
import { useJobStore } from '~/stores/useJobStore'
import { useQueueStore } from '~/stores/useQueueStore'
import { exportUrl } from '~/utils/export-url'
import { describeOutcome, handled, mergeOutcomes, noOutcome } from '~/utils/job-outcome'

const NOW = 1_800_000_000_000
const install = (failureRate = 0) => setApi(createMockDriver({ latencyMs: [0, 0], failureRate, now: () => NOW }))

beforeEach(() => setActivePinia(createPinia()))

describe('job outcomes', () => {
  it('merges chunks and keeps refused and changed jobs on the list', () => {
    const total = noOutcome()
    mergeOutcomes(total, { succeeded: 2, missing: ['a'], unsupported: ['b'], conflicted: [], unsearched: ['u'] })
    mergeOutcomes(total, { succeeded: 1, missing: [], unsupported: [], conflicted: ['c'], unsearched: [] })
    expect(total).toEqual({ succeeded: 3, missing: ['a'], unsupported: ['b'], conflicted: ['c'], unsearched: ['u'] })
    expect(handled({ succeeded: 1, missing: ['a'], unsupported: ['b'], conflicted: ['c'], unsearched: ['u'] }, ['a', 'b', 'c', 'd', 'u'])).toEqual(['a', 'd'])
  })

  it('says what was skipped', () => {
    expect(describeOutcome('retried', { succeeded: 3, missing: [], unsupported: [], conflicted: [], unsearched: [] })).toMatchObject({ text: '3 retried', skipped: 0 })
    expect(describeOutcome('deleted', { succeeded: 1, missing: ['a'], unsupported: ['b', 'c'], conflicted: [], unsearched: ['u'] })).toMatchObject({ skipped: 4, detail: '1 already gone, 2 cannot be done from their state, 0 changed meanwhile, 1 not found within the search limit (they may still exist)' })
  })
})

describe('export links', () => {
  it('builds the download address, with the queue filter only when there is one', () => {
    expect(exportUrl('', 'queues', 'csv')).toBe('/api/v1/export/queues?format=csv')
    expect(exportUrl('/console/', 'dlq', 'json', { queue: 'mail ers' })).toBe('/console/api/v1/export/dlq?format=json&queue=mail+ers')
    expect(exportUrl('', 'dlq', 'csv', { queue: null })).toBe('/api/v1/export/dlq?format=csv')
  })
})

describe('job store', () => {
  it('waits for a queue before listing waiting jobs', async () => {
    install()
    const store = useJobStore()
    await store.show('waiting', null)
    expect(store.needsQueue).toBe(true)
    expect(store.items).toEqual([])
    expect(store.loaded).toBe(true)
  })

  it('lists a state, pages with the cursor, and drops the old rows when the view changes', async () => {
    install()
    const queues = useQueueStore()
    await queues.load()
    const name = queues.queues[0]!.name
    const store = useJobStore()

    await store.show('waiting', name)
    expect(store.items.length).toBeGreaterThan(0)
    expect(store.items.every((j) => j.state === 'waiting' && j.queue === name)).toBe(true)
    const first = store.items.length
    if (store.cursor) {
      await store.load(false)
      expect(store.items.length).toBeGreaterThan(first)
    }

    const pending = store.show('delayed', null)
    expect(store.items).toEqual([]) // not another list's rows under the new heading
    await pending
    expect(store.items.every((j) => j.state === 'delayed')).toBe(true)
  })

  it('runs delayed jobs now, taking them off the list, and reports what it did', async () => {
    install()
    const store = useJobStore()
    await store.show('delayed', null)
    const picked = store.items.slice(0, 2).map((j) => j.jid)
    expect(picked.length).toBe(2)

    const outcome = await store.retry([...picked, 'not-a-job'])
    expect(outcome).toMatchObject({ succeeded: 2, missing: ['not-a-job'] })
    expect(store.items.some((j) => picked.includes(j.jid))).toBe(false)
    expect((await getApi().jobs.get(picked[0]!)).state).toBe('waiting')
  })

  it('keeps jobs the server refused to retry on the list', async () => {
    install()
    const queues = useQueueStore()
    await queues.load()
    const store = useJobStore()
    await store.show('waiting', queues.queues[0]!.name)
    const jid = store.items[0]!.jid

    const outcome = await store.retry([jid])
    expect(outcome.unsupported).toEqual([jid])
    expect(store.items.some((j) => j.jid === jid)).toBe(true)
  })

  it('deletes selected jobs and clears the selection', async () => {
    install()
    const store = useJobStore()
    await store.show('delayed', null)
    const target = store.items[0]!.jid
    store.toggle(target)
    expect(store.selected.has(target)).toBe(true)

    const outcome = await store.remove([target])
    expect(outcome.succeeded).toBe(1)
    expect(store.selected.size).toBe(0)
    expect(store.items.some((j) => j.jid === target)).toBe(false)
    await expect(getApi().jobs.get(target)).rejects.toMatchObject({ code: 'not_found' })
  })

  it('does not delete a job a worker is running', async () => {
    install()
    const queues = useQueueStore()
    await queues.load()
    const store = useJobStore()
    await store.show('processing', null)
    const running = store.items[0]
    if (!running) return // the mock may have none running
    const outcome = await store.remove([running.jid])
    expect(outcome.unsupported).toEqual([running.jid])
    expect(store.items.some((j) => j.jid === running.jid)).toBe(true)
  })

  it('stops at a failed chunk, keeps the rows, and rethrows', async () => {
    install(1)
    const store = useJobStore()
    await store.show('delayed', null)
    const before = store.items.length

    await expect(store.remove([store.items[0]!.jid])).rejects.toMatchObject({ code: 'unavailable' })
    expect(store.items.length).toBe(before)
    expect(store.bulk).toBeNull()
  })
})
