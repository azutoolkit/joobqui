import type { AttributeCondition, AttributeDef, AttributeQuery, AttributeType, FilterOp } from '~/types/workflowFeatures'
import { timeToRfc3339, validateValue } from '~/utils/attributes'

/** The operators an attribute type supports: eq for all, range for int, float and time, prefix for keyword. */
export function opsFor(type: AttributeType): FilterOp[] {
  switch (type) {
    case 'keyword': return ['eq', 'prefix']
    case 'bool': return ['eq']
    default: return ['eq', 'range']
  }
}

export const OP_LABEL: Record<FilterOp, string> = { eq: 'equals', prefix: 'starts with', range: 'between' }

export const emptyCondition = (name = '', op: FilterOp = 'eq'): AttributeCondition => ({ name, op, value: '', from: '', to: '' })

/** Whether a condition is filled in well enough to send; the message is for the builder. */
export function validateCondition(c: AttributeCondition, def: AttributeDef | undefined): string | null {
  if (!def) return 'Choose an attribute.'
  if (def.masked) return 'Values of this attribute are hidden, so it cannot be searched.'
  if (!opsFor(def.type).includes(c.op)) return `"${OP_LABEL[c.op]}" does not suit a ${def.type} attribute.`
  if (c.op === 'range') {
    if (c.from.trim() === '' && c.to.trim() === '') return 'Give a lower or an upper end.'
    for (const end of [c.from, c.to]) {
      if (end.trim() === '') continue
      const problem = validateValue(def.type, end)
      if (problem) return problem
    }
    return null
  }
  return validateValue(def.type, c.value)
}

const text = (def: AttributeDef | undefined, v: string) => (def?.type === 'time' ? timeToRfc3339(v) : v)

/**
 * The `eq`, `range` and `prefix` parameters for a list call. Conditions that are not valid are left out (the builder
 * shows why); a time is sent as RFC 3339, so the URL and the API read it the same way.
 */
export function toAttributeQuery(conditions: AttributeCondition[], catalog: AttributeDef[]): AttributeQuery {
  const query: Required<AttributeQuery> = { eq: [], range: [], prefix: [] }
  for (const c of conditions) {
    const def = catalog.find((d) => d.name === c.name)
    if (validateCondition(c, def)) continue
    if (c.op === 'range') query.range.push(`${c.name}:${text(def, c.from.trim())}..${text(def, c.to.trim())}`)
    else query[c.op].push(`${c.name}:${text(def, def?.type === 'keyword' ? c.value : c.value.trim())}`)
  }
  return {
    ...(query.eq.length ? { eq: query.eq } : {}),
    ...(query.range.length ? { range: query.range } : {}),
    ...(query.prefix.length ? { prefix: query.prefix } : {}),
  }
}

export const hasAttributeFilter = (q: AttributeQuery): boolean => !!(q.eq?.length || q.range?.length || q.prefix?.length)
export const countConditions = (q: AttributeQuery): number => (q.eq?.length ?? 0) + (q.range?.length ?? 0) + (q.prefix?.length ?? 0)

type RouteValue = string | null | (string | null)[] | undefined
const many = (v: RouteValue): string[] => (Array.isArray(v) ? v : v == null ? [] : [v]).filter((x): x is string => typeof x === 'string' && x !== '')

/** Reads the conditions back from URL parameters (`eq=name:value`; the name ends at the first colon, a range splits at the first `..`). */
export function parseConditions(query: Record<string, RouteValue>, max = Number.POSITIVE_INFINITY): AttributeCondition[] {
  const out: AttributeCondition[] = []
  for (const op of ['eq', 'prefix', 'range'] as const) {
    for (const raw of many(query[op])) {
      const colon = raw.indexOf(':')
      if (colon < 1) continue
      const name = raw.slice(0, colon)
      const rest = raw.slice(colon + 1)
      if (op === 'range') {
        const dots = rest.indexOf('..')
        if (dots < 0) continue
        out.push({ ...emptyCondition(name, 'range'), from: rest.slice(0, dots), to: rest.slice(dots + 2) })
      } else out.push({ ...emptyCondition(name, op), value: rest })
    }
  }
  return out.slice(0, max)
}

/** The URL parameters for a list of valid conditions (the same strings the API takes). */
export const conditionsToUrl = (q: AttributeQuery): Record<string, string[] | undefined> => ({ eq: q.eq, range: q.range, prefix: q.prefix })

/** One condition as words for a chip: `customer = acme`, `total 100 to 200`, `customer starts with ac`. */
export function describeCondition(c: AttributeCondition): string {
  if (c.op === 'range') return `${c.name} ${c.from || '…'} to ${c.to || '…'}`
  return `${c.name} ${c.op === 'eq' ? '=' : 'starts with'} ${c.value}`
}

/** The notice under a filtered list; `matched` counts what the engine found among at most `max_scan` candidates. */
export function matchedNotice(matched: number | undefined, truncated: boolean | undefined, maxScan: number): string | null {
  if (matched === undefined) return null
  const found = `${matched} ${matched === 1 ? 'run matches' : 'runs match'}`
  return truncated
    ? `${found} among the ${maxScan} the engine looked at; there may be more. Narrow the filter (put the most selective condition first).`
    : `${found}.`
}
