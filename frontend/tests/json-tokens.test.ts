import { describe, expect, it } from 'vitest'
import { tokenizeJson } from '~/utils/json-tokens'

describe('tokenizeJson', () => {
  it('reassembles to the original text and tags keys, strings, numbers, literals', () => {
    const text = JSON.stringify({ a: 'x "q"', n: -1.5e2, ok: true, none: null, list: [1] }, null, 2)
    const tokens = tokenizeJson(text)
    expect(tokens.map((t) => t.text).join('')).toBe(text)
    const kinds = Object.fromEntries(tokens.filter((t) => t.type !== 'punct').map((t) => [t.text, t.type]))
    expect(kinds['"a"']).toBe('key')
    expect(kinds['"x \\"q\\""']).toBe('string')
    expect(kinds['-1.5e2'] ?? kinds['-150']).toBe('number')
    expect(kinds.true).toBe('literal')
  })
})
