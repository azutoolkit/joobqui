export type JsonTokenType = 'key' | 'string' | 'number' | 'literal' | 'punct' | 'encrypted'

/** What the API shows for a value sealed by `encrypted_property`; the console never has the key. */
export const ENCRYPTED_TEXT = '[encrypted]'
export interface JsonToken {
  type: JsonTokenType
  text: string
}

const PATTERN = /("(?:\\.|[^"\\])*")(\s*:)?|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|\b(true|false|null)\b|([{}[\],:\s]+)/g

/** Splits pretty-printed JSON into coloured pieces without any dependency. */
export function tokenizeJson(text: string): JsonToken[] {
  const out: JsonToken[] = []
  for (const m of text.matchAll(PATTERN)) {
    if (m[1] !== undefined) {
      out.push({ type: m[2] ? 'key' : m[1] === JSON.stringify(ENCRYPTED_TEXT) || m[1] === '"[redacted]"' ? 'encrypted' : 'string', text: m[1] })
      if (m[2]) out.push({ type: 'punct', text: m[2] })
    } else if (m[3] !== undefined) out.push({ type: 'number', text: m[3] })
    else if (m[4] !== undefined) out.push({ type: 'literal', text: m[4] })
    else if (m[5] !== undefined) out.push({ type: 'punct', text: m[5] })
  }
  return out
}
