export function useSharedIdentity() {
  const isLive = ref(useRuntimeConfig().public.mockMode !== true)
  const issuer = ref(''), error = ref('')
  onMounted(async () => {
    if (!isLive.value) return
    try {
      const response = await fetch(`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/license`, { credentials: 'same-origin' })
      const body = await response.json()
      const url = new URL(String(body.issuer))
      if (url.hostname === 'localhost' || url.hostname === '127.0.0.1') { isLive.value = false; return }
      if (!response.ok || body.shared_login !== true || url.protocol !== 'https:' || url.username || url.password) throw new Error()
      issuer.value = url.origin
    } catch { error.value = 'The shared identity service could not be verified. Contact your administrator.' }
  })
  return { get live() { return isLive.value }, issuer, error }
}
