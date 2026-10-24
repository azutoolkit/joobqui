import type { AttributeDef, AttributeType } from '~/types/workflowFeatures'
import type { AttributeValue } from '~/types/workflow'
import { ENCRYPTED_TEXT } from '~/utils/json-tokens'
import { formatDateTime } from '~/utils/format'

export const REDACTED_TEXT = '[redacted]'
export const ATTRIBUTE_NAME = /^[a-z][a-z0-9_]{0,47}$/
export const ATTRIBUTE_TYPES: AttributeType[] = ['keyword', 'int', 'float', 'bool', 'time']
const MAX_SAFE = 2 ** 53

export const isEncrypted = (value: unknown): boolean => value === ENCRYPTED_TEXT
export const isRedacted = (value: unknown): boolean => value === REDACTED_TEXT

/** How a stored value is drawn: sealed and hidden values never show as text. */
export type ShownAttribute = { kind: 'encrypted' } | { kind: 'hidden' } | { kind: 'value'; text: string }

export function showAttribute(def: AttributeDef | undefined, value: AttributeValue): ShownAttribute {
  if (isEncrypted(value)) return { kind: 'encrypted' }
  if (def?.masked || isRedacted(value)) return { kind: 'hidden' }
  if (def?.type === 'time' && typeof value === 'number') return { kind: 'value', text: formatDateTime(value) }
  return { kind: 'value', text: String(value) }
}

export const validateAttributeName = (name: string): string | null =>
  ATTRIBUTE_NAME.test(name) ? null : 'Use lower case letters, digits and underscores, starting with a letter (up to 48 characters).'

const byteLength = (s: string) => new TextEncoder().encode(s).length

/** Accepts epoch ms digits, an RFC 3339 time, a date (read as UTC midnight) or a date and minutes (read as UTC); returns epoch ms or null. */
export function parseTime(text: string): number | null {
  const t = text.trim()
  // Epoch milliseconds only: ten digits could be seconds, so they are refused rather than read as 1970.
  if (/^-?\d{12,}$/.test(t)) return Number(t)
  if (/^-?\d{1,11}$/.test(t)) return null
  let iso = t
  if (/^\d{4}-\d\d-\d\d$/.test(t)) iso = `${t}T00:00:00Z`
  else if (/^\d{4}-\d\d-\d\d[T ]\d\d:\d\d(:\d\d(\.\d+)?)?$/.test(t)) iso = `${t.replace(' ', 'T')}${/:\d\d:\d\d/.test(t) ? '' : ':00'}Z`
  else if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)$/.test(t)) return null
  const ms = Date.parse(iso)
  return Number.isNaN(ms) ? null : ms
}

/** The RFC 3339 spelling the API reads, from whatever `parseTime` accepts; text it cannot read, and epoch digits, are returned as they are. */
export const timeToRfc3339 = (text: string): string => {
  const ms = parseTime(text)
  return ms === null || /^-?\d+$/.test(text.trim()) ? text.trim() : new Date(ms).toISOString()
}

/** Checks one typed value against an attribute type; returns the message for the form, or null. */
export function validateValue(type: AttributeType, text: string, maxKeywordBytes = 256): string | null {
  const t = text.trim()
  switch (type) {
    case 'keyword':
      if (text.length === 0) return 'Enter a value.'
      return byteLength(text) > maxKeywordBytes ? `At most ${maxKeywordBytes} bytes.` : null
    case 'int':
      if (!/^-?\d+$/.test(t)) return 'Enter a whole number.'
      return Math.abs(Number(t)) > MAX_SAFE ? 'Out of range (±2^53).' : null
    case 'float':
      return /^-?\d+(\.\d+)?([eE][+-]?\d+)?$/.test(t) && Number.isFinite(Number(t)) ? null : 'Enter a number (like 12 or 0.5; no trailing dot).'
    case 'bool':
      return t === 'true' || t === 'false' ? null : 'Choose true or false.'
    case 'time':
      return parseTime(t) === null ? 'Use a date (2026-12-01), a date and time (2026-12-01T09:30), RFC 3339 or epoch milliseconds (13 digits).' : null
  }
}

/** The value to send for a typed one (already validated). Time goes as epoch ms. */
export function toAttributeValue(type: AttributeType, text: string): AttributeValue {
  const t = text.trim()
  switch (type) {
    case 'keyword': return text
    case 'int': return Number(t)
    case 'float': return Number(t)
    case 'bool': return t === 'true'
    case 'time': return parseTime(t)!
  }
}
