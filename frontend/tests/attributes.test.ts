import { describe, expect, it } from 'vitest'
import { ALL_FEATURES_ON, featureOn, type Capabilities } from '~/types/api'
import type { AttributeDef } from '~/types/workflowFeatures'
import { parseTime, showAttribute, timeToRfc3339, toAttributeValue, validateAttributeName, validateValue } from '~/utils/attributes'
import { tokenizeJson } from '~/utils/json-tokens'
import {
  conditionsToUrl, describeCondition, emptyCondition, hasAttributeFilter, matchedNotice, opsFor, parseConditions, toAttributeQuery, validateCondition,
} from '~/utils/searchFilters'

const catalog: AttributeDef[] = [
  { name: 'customer', type: 'keyword', system: false, masked: false },
  { name: 'total', type: 'float', system: false, masked: false },
  { name: 'priority', type: 'int', system: false, masked: false },
  { name: 'urgent', type: 'bool', system: false, masked: false },
  { name: 'due', type: 'time', system: false, masked: false },
  { name: 'api_token', type: 'keyword', system: false, masked: true },
]
const def = (name: string) => catalog.find((d) => d.name === name)

describe('attribute values', () => {
  it('shows [encrypted] and [redacted] and masked names as chips that carry no text', () => {
    expect(showAttribute(def('customer'), '[encrypted]')).toEqual({ kind: 'encrypted' })
    expect(showAttribute(def('customer'), '[redacted]')).toEqual({ kind: 'hidden' })
    expect(showAttribute(def('api_token'), 'whatever')).toEqual({ kind: 'hidden' })
    expect(showAttribute(def('customer'), 'acme')).toEqual({ kind: 'value', text: 'acme' })
    expect(showAttribute(def('priority'), 3)).toEqual({ kind: 'value', text: '3' })
    const time = showAttribute(def('due'), Date.parse('2026-12-01T09:30:00Z'))
    expect(time.kind === 'value' && time.text).toContain('2026-12-01')
  })

  it('tokenizes a sealed JSON value as its own token, never as a string', () => {
    const tokens = tokenizeJson(JSON.stringify({ card: '[encrypted]', note: 'plain' }, null, 2))
    expect(tokens.find((t) => t.text === '"[encrypted]"')?.type).toBe('encrypted')
    expect(tokens.find((t) => t.text === '"plain"')?.type).toBe('string')
    expect(tokens.map((t) => t.text).join('')).toContain('[encrypted]') // lossless; the viewer draws the chip instead of the text
  })

  it('reads times the way the API does', () => {
    expect(parseTime('2026-12-01')).toBe(Date.parse('2026-12-01T00:00:00Z'))
    expect(parseTime('2026-12-01T09:30')).toBe(Date.parse('2026-12-01T09:30:00Z'))
    expect(parseTime('2026-12-01T09:30:00+02:00')).toBe(Date.parse('2026-12-01T07:30:00Z'))
    expect(parseTime('1796000000000')).toBe(1_796_000_000_000)
    expect(parseTime('tomorrow')).toBeNull()
    expect(parseTime('1796000000')).toBeNull() // ten digits: seconds or milliseconds? refused
    expect(timeToRfc3339('2026-12-01')).toBe('2026-12-01T00:00:00.000Z')
    expect(timeToRfc3339('1796000000000')).toBe('1796000000000')
  })

  it('validates a value against its type and converts it', () => {
    expect(validateValue('int', '4.5')).toMatch(/whole/)
    expect(validateValue('int', '42')).toBeNull()
    expect(validateValue('float', 'abc')).toMatch(/number/)
    expect(validateValue('float', '5.')).toMatch(/number/)
    expect(validateValue('float', '.5')).toMatch(/number/)
    expect(validateValue('float', '-2.5e3')).toBeNull()
    expect(validateValue('bool', 'yes')).toMatch(/true or false/)
    expect(validateValue('keyword', '')).toMatch(/Enter/)
    expect(validateValue('keyword', 'é'.repeat(200))).toMatch(/256/) // bytes, not characters
    expect(validateValue('time', 'nope')).toMatch(/date/)
    expect(toAttributeValue('int', ' 7 ')).toBe(7)
    expect(toAttributeValue('bool', 'true')).toBe(true)
    expect(toAttributeValue('time', '2026-12-01')).toBe(Date.parse('2026-12-01T00:00:00Z'))
    expect(toAttributeValue('keyword', ' keep spaces ')).toBe(' keep spaces ')
  })

  it('checks the name rule of the API', () => {
    expect(validateAttributeName('customer_tier')).toBeNull()
    expect(validateAttributeName('Customer')).not.toBeNull()
    expect(validateAttributeName('9lives')).not.toBeNull()
    expect(validateAttributeName('a'.repeat(49))).not.toBeNull()
  })
})

describe('attribute search conditions', () => {
  it('offers the operators each type supports', () => {
    expect(opsFor('keyword')).toEqual(['eq', 'prefix'])
    expect(opsFor('bool')).toEqual(['eq'])
    expect(opsFor('int')).toEqual(['eq', 'range'])
    expect(opsFor('time')).toEqual(['eq', 'range'])
  })

  it('refuses a condition that does not suit its attribute', () => {
    expect(validateCondition({ ...emptyCondition('customer', 'range'), from: '1' }, def('customer'))).toMatch(/does not suit/)
    expect(validateCondition({ ...emptyCondition('total', 'prefix'), value: '1' }, def('total'))).toMatch(/does not suit/)
    expect(validateCondition({ ...emptyCondition('api_token'), value: 'x' }, def('api_token'))).toMatch(/hidden/)
    expect(validateCondition({ ...emptyCondition('ghost'), value: 'x' }, undefined)).toMatch(/Choose/)
    expect(validateCondition({ ...emptyCondition('total', 'range') }, def('total'))).toMatch(/lower or an upper/)
    expect(validateCondition({ ...emptyCondition('total', 'range'), from: '100' }, def('total'))).toBeNull()
    expect(validateCondition({ ...emptyCondition('priority'), value: 'x' }, def('priority'))).toMatch(/whole/)
  })

  it('builds the repeated eq, prefix and range parameters, leaving out what is not valid', () => {
    const query = toAttributeQuery(
      [
        { ...emptyCondition('customer'), value: 'acme' },
        { ...emptyCondition('customer', 'prefix'), value: 'ac' },
        { ...emptyCondition('total', 'range'), from: '100', to: '200' },
        { ...emptyCondition('due', 'range'), from: '2026-12-01' },
        { ...emptyCondition('urgent'), value: 'true' },
        { ...emptyCondition('priority'), value: 'oops' },
        { ...emptyCondition('api_token'), value: 'x' },
      ],
      catalog,
    )
    expect(query).toEqual({
      eq: ['customer:acme', 'urgent:true'],
      prefix: ['customer:ac'],
      range: ['total:100..200', 'due:2026-12-01T00:00:00.000Z..'],
    })
    expect(hasAttributeFilter(query)).toBe(true)
    expect(hasAttributeFilter(toAttributeQuery([], catalog))).toBe(false)
  })

  it('round-trips through URL parameters, a time keeping its colons and a range its open end', () => {
    const conditions = [
      { ...emptyCondition('customer'), value: 'acme:eu' },
      { ...emptyCondition('due', 'range'), from: '2026-12-01T00:00:00.000Z', to: '' },
      { ...emptyCondition('total', 'range'), from: '', to: '99.5' },
    ]
    const url = conditionsToUrl(toAttributeQuery(conditions, catalog))
    const back = parseConditions(url as Record<string, string[]>)
    expect(new Set(back.map(describeCondition))).toEqual(new Set(['customer = acme:eu', 'total … to 99.5', 'due 2026-12-01T00:00:00.000Z to …']))
    expect(back.find((c) => c.name === 'due')).toMatchObject({ op: 'range', from: '2026-12-01T00:00:00.000Z', to: '' })
    expect(back.find((c) => c.name === 'customer')).toMatchObject({ op: 'eq', value: 'acme:eu' }) // the name ends at the first colon
    expect(parseConditions({ eq: 'no-colon', range: 'x:no-dots', prefix: [''] })).toEqual([])
    expect(parseConditions({ eq: 'customer:acme' })).toHaveLength(1) // a single parameter is not an array
  })

  it('words the matched notice, warning when the scan was cut short', () => {
    expect(matchedNotice(undefined, undefined, 5000)).toBeNull()
    expect(matchedNotice(1, false, 5000)).toBe('1 run matches.')
    expect(matchedNotice(12, false, 5000)).toBe('12 runs match.')
    expect(matchedNotice(40, true, 5000)).toMatch(/5000.*may be more.*Narrow/)
  })
})

describe('capability gating', () => {
  const caps = (features: Partial<Capabilities['features']>): Capabilities => ({
    api_version: 1, versions: {}, features: { ...ALL_FEATURES_ON, ...features }, limits: { max_page: 200, max_payload_bytes: 1 },
  })

  it('treats everything as on until the capabilities are known', () => {
    expect(featureOn(null, 'workflow_updates')).toBe(true)
  })

  it('reads a newer flag the server did not send as off, an older one as on', () => {
    const older = caps({})
    delete older.features.workflow_updates
    delete older.features.schedules
    expect(featureOn(older, 'workflow_updates')).toBe(false)
    expect(featureOn(older, 'schedules')).toBe(true)
    expect(featureOn(caps({ workflow_replay: false }), 'workflow_replay')).toBe(false)
    expect(featureOn(caps({}), 'workflow_replay')).toBe(true)
  })
})
