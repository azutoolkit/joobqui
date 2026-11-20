const STRIPE_HOSTS = ['checkout.stripe.com', 'billing.stripe.com']

/**
 * The address the console may send the browser to after a Checkout or portal call: https, on Stripe's own hosts or on the
 * account's Stripe custom domain (`billing_domain` of the licensing status), no credentials, no port. The portal checks
 * the same on the server; this is the second check.
 */
export function billingRedirect(raw: string, customDomain?: string | null): string {
  const url = new URL(raw)
  const hosts = customDomain ? [...STRIPE_HOSTS, customDomain.trim().toLowerCase()] : STRIPE_HOSTS
  if (url.protocol !== 'https:' || !hosts.includes(url.hostname) || url.username || url.password || url.port) throw new Error('billing_redirect_invalid')
  return url.href
}
