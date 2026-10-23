import { beforeEach, describe, expect, it } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { createLiveDriver } from '~/services/api/liveDriver'
import { createMockDriver } from '~/services/api/mockDriver'
import { setApi } from '~/services/api/registry'
import type { Http } from '~/services/api/http'
import { useScheduleStore } from '~/stores/useScheduleStore'
import { ApiError } from '~/types/api'
import type { Schedule } from '~/types/schedule'
import { formatInZone, nextRunAt, scheduleState } from '~/utils/schedule'

const NOW = Date.parse('2026-03-07T15:00:00Z')

const schedule = (over: Partial<Schedule> = {}): Schedule => ({
  id: 'emailjob-1', name: 'EmailJob', kind: 'cron', expression: '0 9 * * *', timezone: 'America/New_York', job_class: 'EmailJob', queue: 'email', args: {},
  paused: false, paused_by: null, next_runs: ['2026-03-08T09:00:00-04:00'], last_run: null, problem: null, ...over,
})

beforeEach(() => setActivePinia(createPinia()))

describe('live driver schedules', () => {
  it('lists, pauses, resumes and runs through the schedules routes, encoding the id', async () => {
    const calls: string[] = []
    const http = (async (method: string, path: string) => {
      calls.push(`${method} ${path}`)
      return method === 'GET' ? { items: [schedule()] } : schedule()
    }) as Http
    const api = createLiveDriver(http, () => ({}) as never)

    expect(await api.schedules.list()).toEqual([schedule()])
    await api.schedules.pause('a/b')
    await api.schedules.resume('a/b')
    await api.schedules.run('a/b')
    expect(calls).toEqual([
      'GET /api/v1/schedules',
      'POST /api/v1/schedules/a%2Fb/pause',
      'POST /api/v1/schedules/a%2Fb/resume',
      'POST /api/v1/schedules/a%2Fb/run',
    ])
  })
})

describe('schedule store', () => {
  const install = (failureRate = 0) => setApi(createMockDriver({ latencyMs: [0, 0], failureRate, now: () => NOW }))

  it('loads the schedules from the backend', async () => {
    install()
    const store = useScheduleStore()
    await store.load()
    expect(store.loaded).toBe(true)
    expect(store.list.length).toBeGreaterThan(0)
    expect(store.pausedCount).toBe(0)
  })

  it('pauses and resumes a schedule in place once the server confirms', async () => {
    install()
    const store = useScheduleStore()
    await store.load()
    const id = store.list[0]!.id

    await store.setPaused(id, true)
    expect(store.list.find((s) => s.id === id)?.paused).toBe(true)
    expect(store.list.find((s) => s.id === id)?.paused_by?.by).toBeTruthy()
    expect(store.pausedCount).toBe(1)

    await store.setPaused(id, false)
    expect(store.list.find((s) => s.id === id)?.paused).toBe(false)
    expect(store.pausedCount).toBe(0)
  })

  it('leaves the row as it was when the call fails, and frees the control', async () => {
    install(1)
    const store = useScheduleStore()
    store.list = [schedule()]
    await expect(store.setPaused('emailjob-1', true)).rejects.toBeInstanceOf(ApiError)
    expect(store.list[0]!.paused).toBe(false)
    expect(store.busy.has('emailjob-1')).toBe(false)
  })

  it('records a run now as the schedule\'s last run', async () => {
    install()
    const store = useScheduleStore()
    await store.load()
    const id = store.list[0]!.id
    const result = await store.runNow(id)
    expect(result.job_id).toBeTruthy()
    expect(store.list.find((s) => s.id === id)?.last_run).toMatchObject({ job_id: result.job_id, trigger: 'manual' })
  })

  it('marks a schedule busy while a request is in flight', async () => {
    install()
    const store = useScheduleStore()
    await store.load()
    const id = store.list[0]!.id
    const pending = store.setPaused(id, true)
    expect(store.busy.has(id)).toBe(true)
    await pending
    expect(store.busy.has(id)).toBe(false)
  })
})

describe('schedule helpers', () => {
  it('reads a time in the schedule\'s own zone', () => {
    expect(formatInZone('2026-03-08T13:00:00+00:00', 'America/New_York')).toMatch(/^2026-03-08 09:00 (EDT|GMT-4)$/)
    expect(formatInZone('2026-03-07T14:00:00+00:00', 'America/New_York')).toMatch(/^2026-03-07 09:00 (EST|GMT-5)$/)
    expect(formatInZone('2026-07-01T00:00:00+00:00', 'Asia/Kolkata')).toMatch(/^2026-07-01 05:30/)
  })

  it('falls back to the text for an unknown zone or time', () => {
    expect(formatInZone('2026-03-08T13:00:00+00:00', 'Mars/Olympus')).toBe('2026-03-08T13:00:00+00:00')
    expect(formatInZone('soon', 'UTC')).toBe('soon')
  })

  it('finds the next run, and none for a schedule that cannot run', () => {
    expect(nextRunAt(schedule())).toBe(Date.parse('2026-03-08T13:00:00Z'))
    expect(nextRunAt(schedule({ next_runs: [] }))).toBeNull()
    expect(nextRunAt(schedule({ problem: 'Invalid cron pattern' }))).toBeNull()
  })

  it('names the state a schedule is in; a problem outranks a pause', () => {
    expect(scheduleState(schedule())).toBe('active')
    expect(scheduleState(schedule({ paused: true }))).toBe('paused')
    expect(scheduleState(schedule({ paused: true, problem: 'x' }))).toBe('problem')
  })
})
