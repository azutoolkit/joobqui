/** What the sign-in page says when single sign-on sent the browser back with `?sso_error=<word>`. The words are coarse on purpose. */
const SSO_ERRORS: Record<string, string> = {
  denied: 'Your account is not allowed to sign in here. Ask an admin for access.',
  unverified: 'The identity provider has not verified your email address.',
  unavailable: 'Single sign-on is not available right now. Try again, or sign in with a password.',
  failed: 'Single sign-on did not complete. Start again from this page.',
}

export function ssoErrorMessage(code: unknown): string | null {
  if (typeof code !== 'string' || !code) return null
  return SSO_ERRORS[code] ?? SSO_ERRORS.failed!
}

/** Where the "Sign in with …" button goes: a full page load, because the server answers with a redirect to the provider. */
export function ssoStartUrl(apiBase: string): string {
  return `${apiBase.replace(/\/+$/, '')}/api/v1/auth/oidc/start`
}
