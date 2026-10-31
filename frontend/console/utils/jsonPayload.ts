export interface JsonToken { text: string; kind: 'key' | 'string' | 'number' | 'literal' | 'punctuation' }
export function formatJsonPayload(value: unknown): { text: string; tokens: JsonToken[]; copyable: boolean; message: string; lines: number } {
  let text: string
  try { text = JSON.stringify(value, null, 2) ?? 'null' } catch { return { text: '', tokens: [], copyable: false, message: 'This value cannot be represented as JSON.', lines: 0 } }
  if (text.length > 262144 || new TextEncoder().encode(text).byteLength > 262144) return { text: '', tokens: [], copyable: false, message: 'This payload exceeds the 256 KiB inspection limit.', lines: 0 }
  const parts = text.split(/("(?:\\.|[^"\\])*"\s*:|"(?:\\.|[^"\\])*"|\btrue\b|\bfalse\b|\bnull\b|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)/g).filter(Boolean)
  const tokens: JsonToken[] = parts.map(text => ({ text, kind: /^".*:\s*$/.test(text) ? 'key' : text.startsWith('"') ? 'string' : /^(true|false|null)$/.test(text) ? 'literal' : /^-?\d/.test(text) ? 'number' : 'punctuation' }))
  return { text, tokens, copyable: true, message: '', lines: text.split('\n').length }
}
