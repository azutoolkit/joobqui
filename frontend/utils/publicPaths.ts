/** Pages anyone may open without a session. A 401 on these must not send the visitor to the sign-in page. */
const PUBLIC_PATHS = ['/login', '/signup', '/forgot', '/reset', '/verify', '/setup']

export function isPublicPath(path: string): boolean {
  const clean = path.replace(/\/+$/, '') || '/'
  return PUBLIC_PATHS.includes(clean)
}

/** The token a mailed link carries in its fragment (`#token=...`, which never reaches a server or a log), or null. */
export function tokenFromHash(hash: string): string | null {
  const token = new URLSearchParams(hash.replace(/^#/, '')).get('token')?.trim()
  return token || null
}
