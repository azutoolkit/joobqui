export interface SelfHostedLicenseInfo {
  shared_login: boolean
  issuer: string
  configured: boolean
  eligible?: boolean
  status?: string
  tier?: string
  max_users?: number
  active_users?: number
  sso_allowed?: boolean
  paid_until?: string | null
  source?: string
}

export function useSharedIdentity() {
  const isLive = ref(false)
  const issuer = ref(''), error = ref('')
  const license = ref<SelfHostedLicenseInfo | null>(null)
  onMounted(async () => {
    if (useRuntimeConfig().public.mockMode === true) return
    try {
      const response = await fetch(`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/license`, { credentials: 'same-origin' })
      if (!response.ok) { isLive.value = false; return }
      const body = await response.json() as SelfHostedLicenseInfo
      license.value = body
      if (body.shared_login !== true) {
        isLive.value = false
        return
      }
      const url = new URL(String(body.issuer))
      if (url.hostname === 'localhost' || url.hostname === '127.0.0.1') { isLive.value = false; return }
      if (url.protocol !== 'https:' || url.username || url.password) throw new Error()
      issuer.value = url.origin
      isLive.value = true
    } catch {
      isLive.value = false
    }
  })
  return { get live() { return isLive.value }, issuer, error, license }
}
