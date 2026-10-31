export function useSharedIdentity() {
  const live = useRuntimeConfig().public.mockMode !== true
  const issuer = ref(''), error = ref('')
  onMounted(async () => {
    if (!live) return
    try {
      const response = await fetch(`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/license`, { credentials: 'same-origin' })
      const body = await response.json()
      const url = new URL(String(body.issuer))
      if (!response.ok || body.shared_login !== true || url.protocol !== 'https:' || url.username || url.password) throw new Error()
      issuer.value = url.origin
    } catch { error.value = 'The shared identity service could not be verified. Contact your administrator.' }
  })
  return { live, issuer, error }
}
