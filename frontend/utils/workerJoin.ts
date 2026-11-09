/** The command that starts a worker with a join token: only the server's address and the token, nothing else. */
export function joinCommand(url: string, token: string): string {
  return [
    'docker run -d --name joobq-worker --restart unless-stopped \\',
    `  -e JOOBQUI_URL=${url.replace(/\/+$/, '')} \\`,
    `  -e JOOBQUI_JOIN_TOKEN=${token} \\`,
    '  "$JOOBQUI_SELF_HOSTED_IMAGE" ./joobqui-selfhosted --worker',
  ].join('\n')
}

/** `1 to 365`, or empty for a token that does not expire. */
export function validJoinDays(text: string): boolean {
  const t = text.trim()
  return t === '' || (/^\d+$/.test(t) && +t >= 1 && +t <= 365)
}
