/** The secret in groups of four, easier to read off a screen and type into an app (apps ignore the spaces). */
export function groupSecret(secret: string): string {
  return secret.replace(/\s+/g, '').replace(/(.{4})/g, '$1 ').trim()
}

/** The recovery codes as a text file's contents, one per line, with a line saying what they are. */
export function recoveryCodesFile(codes: string[], account: string): string {
  return ['JoobQ Console recovery codes for ' + account, 'Each works once. Keep them somewhere safe.', '', ...codes, ''].join('\n')
}
