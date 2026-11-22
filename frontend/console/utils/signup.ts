/** The body of `POST /auth/signup`. `accept_terms` is the box for the Terms of Service and the Privacy Policy; the portal refuses `false`. */
export function signupBody(email: string, username: string, password: string, organizationName: string, acceptTerms: boolean) {
  return {
    email: email.trim(),
    username: username.trim(),
    password,
    organization_name: organizationName.trim(),
    accept_terms: acceptTerms,
  }
}
