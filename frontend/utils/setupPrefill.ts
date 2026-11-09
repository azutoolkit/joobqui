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
  if (plain) {
    const user = decodeUser(plain[1])
    if (user !== null) return { mode: 'host', host: plain[2]!, port: Number(plain[3] ?? 6379), user }
  }
  return { mode: 'url', url: text }
}

// The percent-decoded user part, '' without one, null when it is not valid percent-encoding (then the URL is shown as is).
function decodeUser(user: string | undefined): string | null {
  if (!user) return ''
  try {
    return decodeURIComponent(user)
  } catch {
    return null
  }
}

const WITH_USER = /^([a-z][a-z0-9+.-]*:\/\/)([^@/?#:]+)@(.*)$/i
const WITH_PASSWORD = /^[a-z][a-z0-9+.-]*:\/\/[^@/?#]*:[^@/?#]*@/i

/** Whether a password typed beside *url* is added to it (`withPassword`): `user` when the URL names a user and no
 * password, `no_user` when it names none (nor is there a URL yet), `in_url` when it carries a password already. */
export type PasswordSlot = 'user' | 'no_user' | 'in_url'

export function passwordSlot(url: string): PasswordSlot {
  const text = url.trim()
  if (WITH_USER.test(text)) return 'user'
  return WITH_PASSWORD.test(text) ? 'in_url' : 'no_user'
}

/** *url* with *password* added after its user, percent-encoded; unchanged when there is no password, no user, or one already. */
export function withPassword(url: string, password: string): string {
  if (!password) return url
  const parts = url.match(WITH_USER)
  return parts ? `${parts[1]}${parts[2]}:${encodeURIComponent(password)}@${parts[3]}` : url
}
