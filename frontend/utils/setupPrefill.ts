// The setup wizard's prefill: addresses the server suggests (JOOBQUI_SETUP_SUGGEST_REDIS_URL and
// JOOBQUI_SETUP_SUGGEST_DATABASE_URL, set by the Compose file), never with a password, which the admin types.

/** What a suggested Redis URL fills: host and port for a plain redis:// address (the password field stays empty), else the URL. */
export type RedisPrefill =
  | { mode: 'host'; host: string; port: number; user: string }
  | { mode: 'url'; url: string }

const PLAIN_REDIS = /^redis:\/\/(?:([^@:/?#]+)@)?([^:/?#@]+)(?::(\d{1,5}))?\/?$/i

export function redisPrefill(url: string | null | undefined): RedisPrefill | null {
  const text = url?.trim()
  if (!text) return null
  const plain = text.match(PLAIN_REDIS)
  if (plain) return { mode: 'host', host: plain[2]!, port: Number(plain[3] ?? 6379), user: plain[1] ? decodeURIComponent(plain[1]) : '' }
  return { mode: 'url', url: text }
}

const WITH_USER = /^([a-z][a-z0-9+.-]*:\/\/)([^@/?#:]+)@(.*)$/i

/** *url* with *password* added after its user, percent-encoded; unchanged when there is no password, no user, or one already. */
export function withPassword(url: string, password: string): string {
  if (!password) return url
  const parts = url.match(WITH_USER)
  return parts ? `${parts[1]}${parts[2]}:${encodeURIComponent(password)}@${parts[3]}` : url
}
