/** The command that starts a worker with a join token: only the server's address and the token, nothing else. A worker
 * serves no HTTP, so the image's health check (made for the web process) is turned off. */
export function joinCommand(url: string, token: string): string {
  return [
    'docker run -d --name joobq-worker --restart unless-stopped --no-healthcheck \\',
    `  -e JOOBQUI_URL=${url.replace(/\/+$/, '')} \\`,
    `  -e JOOBQUI_JOIN_TOKEN=${token} \\`,
    '  "$JOOBQUI_SELF_HOSTED_IMAGE" ./joobqui-selfhosted --worker',
  ].join('\n')
}

/** `1 to 365`, or empty (with "never" chosen) for a token that does not expire. */
export function validJoinDays(text: string): boolean {
  const t = text.trim()
  return t === '' || (/^\d+$/.test(t) && +t >= 1 && +t <= 365)
}

/** A new token expires in 90 days unless the operator picks "never". */
export const DEFAULT_JOIN_DAYS = '90'

/** The lifetime part of a create request: `expires_in_days`, or nothing for a token that never expires. */
export function joinExpiry(days: string, never: boolean): { expires_in_days?: number } {
  return never || !days.trim() ? {} : { expires_in_days: +days.trim() }
}
