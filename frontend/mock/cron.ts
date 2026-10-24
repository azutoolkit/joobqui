// A small cron evaluator for the mock backend (five fields, `@` macros, names, lists, ranges and steps) that reads the pattern in an IANA zone.

const MACROS: Record<string, string> = { '@yearly': '0 0 1 1 *', '@annually': '0 0 1 1 *', '@monthly': '0 0 1 * *', '@weekly': '0 0 * * 0', '@daily': '0 0 * * *', '@midnight': '0 0 * * *', '@hourly': '0 * * * *' }
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
const DAYS = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']

function field(text: string, min: number, max: number, names?: string[]): { values: Set<number>; star: boolean } {
  const values = new Set<number>()
  const num = (t: string) => {
    const named = names?.indexOf(t.toLowerCase().slice(0, 3))
    const n = named !== undefined && named >= 0 ? named + (min === 1 ? 1 : 0) : Number(t)
    if (!Number.isInteger(n) || n < min || n > max + (names === DAYS ? 1 : 0)) throw new Error(`bad cron field "${text}"`)
    return names === DAYS && n === 7 ? 0 : n
  }
  for (const part of text.split(',')) {
    const [range = '', stepText] = part.split('/')
    const step = stepText === undefined ? 1 : Number(stepText)
    if (!Number.isInteger(step) || step < 1) throw new Error(`bad cron step "${part}"`)
    let lo = min
    let hi = max
    if (range !== '*') {
      const [a = '', b] = range.split('-')
      lo = num(a)
      hi = b === undefined ? (stepText === undefined ? lo : max) : num(b)
    }
    for (let v = lo; v <= hi; v += step) values.add(v)
  }
  return { values, star: text === '*' || text.startsWith('*/') }
}

/** Throws on an expression the mock cannot read; `ok` is for validating a form. */
export function parseCron(expression: string) {
  const text = MACROS[expression.trim().toLowerCase()] ?? expression.trim()
  const parts = text.split(/\s+/)
  if (parts.length !== 5) throw new Error('a cron expression has five fields')
  return {
    minute: field(parts[0]!, 0, 59), hour: field(parts[1]!, 0, 23), dom: field(parts[2]!, 1, 31),
    month: field(parts[3]!, 1, 12, MONTHS), dow: field(parts[4]!, 0, 6, DAYS),
  }
}

export function isValidZone(zone: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: zone })
    return true
  } catch {
    return false
  }
}

/** Offset of `zone` from UTC at an instant, in ms. */
export function zoneOffset(ms: number, zone: string): number {
  const parts = new Intl.DateTimeFormat('en-US', { timeZone: zone, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric' }).formatToParts(new Date(ms))
  const p = Object.fromEntries(parts.map((x) => [x.type, Number(x.value)])) as Record<string, number>
  return Date.UTC(p.year!, p.month! - 1, p.day!, p.hour!, p.minute!, p.second!) - Math.floor(ms / 1000) * 1000
}

/** The next fire times strictly after `from`, at most `count`, none later than `until` (a year ahead by default). */
export function nextCronFires(expression: string, zone: string, from: number, count: number, until = from + 400 * 86_400_000): number[] {
  const cron = parseCron(expression)
  const out: number[] = []
  const start = from + zoneOffset(from, zone)
  const day0 = Math.floor(start / 86_400_000)
  for (let i = 0; i < 800 && out.length < count; i++) {
    const day = new Date((day0 + i) * 86_400_000)
    const dom = day.getUTCDate()
    const dow = day.getUTCDay()
    const dayOk = cron.dom.star || cron.dow.star ? cron.dom.values.has(dom) && cron.dow.values.has(dow) : cron.dom.values.has(dom) || cron.dow.values.has(dow)
    if (!dayOk || !cron.month.values.has(day.getUTCMonth() + 1)) continue
    for (const h of [...cron.hour.values].sort((a, b) => a - b)) {
      for (const m of [...cron.minute.values].sort((a, b) => a - b)) {
        const local = day.getTime() + h * 3_600_000 + m * 60_000
        let utc = local - zoneOffset(local, zone)
        utc = local - zoneOffset(utc, zone)
        if (utc > from && utc <= until && out.length < count) out.push(utc)
      }
    }
  }
  return out
}

/** Interval fire times counted from `anchor`. */
export function nextIntervalFires(intervalMs: number, anchor: number, from: number, count: number): number[] {
  const first = anchor + Math.max(1, Math.floor((from - anchor) / intervalMs) + 1) * intervalMs
  return Array.from({ length: count }, (_, i) => first + i * intervalMs)
}
