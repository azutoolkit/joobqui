import type { DiffOp } from '~/types/workflow'

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)

const escape = (key: string) => key.replace(/~/g, '~0').replace(/\//g, '~1')

/** Structural diff of two JSON values as add/remove/replace operations (RFC 6901 paths). */
export function diff(before: unknown, after: unknown, path = ''): DiffOp[] {
  if (Object.is(before, after)) return []

  if (isObject(before) && isObject(after)) {
    const ops: DiffOp[] = []
    for (const key of Object.keys(before)) {
      const child = `${path}/${escape(key)}`
      if (!(key in after)) ops.push({ op: 'remove', path: child, old: before[key] })
      else ops.push(...diff(before[key], after[key], child))
    }
    for (const key of Object.keys(after)) {
      if (!(key in before)) ops.push({ op: 'add', path: `${path}/${escape(key)}`, value: after[key] })
    }
    return ops
  }

  if (Array.isArray(before) && Array.isArray(after)) {
    const ops: DiffOp[] = []
    const shared = Math.min(before.length, after.length)
    for (let i = 0; i < shared; i++) ops.push(...diff(before[i], after[i], `${path}/${i}`))
    for (let i = shared; i < after.length; i++) ops.push({ op: 'add', path: `${path}/${i}`, value: after[i] })
    for (let i = before.length - 1; i >= shared; i--) ops.push({ op: 'remove', path: `${path}/${i}`, old: before[i] })
    return ops
  }

  return [{ op: 'replace', path: path || '/', old: before, value: after }]
}
