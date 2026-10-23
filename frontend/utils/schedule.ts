import type { Schedule } from '~/types/schedule'

/** "2026-03-08 09:00 EDT": an RFC 3339 time as a person in the schedule's own zone reads it. Falls back to the text itself. */
export function formatInZone(iso: string, timezone: string): string {
  const at = new Date(iso)
  if (Number.isNaN(at.getTime())) return iso
  try {
    const parts = new Intl.DateTimeFormat('en-CA', {
      timeZone: timezone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZoneName: 'short',
    }).formatToParts(at)
    const get = (type: string) => parts.find((p) => p.type === type)?.value ?? ''
    return `${get('year')}-${get('month')}-${get('day')} ${get('hour')}:${get('minute')} ${get('timeZoneName')}`
  } catch {
    return iso
  }
}

/** The next time the schedule will actually fire as a timestamp, or null (no runs, or it cannot run). */
export function nextRunAt(schedule: Schedule): number | null {
  if (schedule.problem) return null
  const first = schedule.next_runs[0]
  return first ? Date.parse(first) : null
}

export type ScheduleState = 'problem' | 'paused' | 'active'

export function scheduleState(schedule: Schedule): ScheduleState {
  return schedule.problem ? 'problem' : schedule.paused ? 'paused' : 'active'
}
