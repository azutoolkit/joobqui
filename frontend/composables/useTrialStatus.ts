/**
 * Trial mode (GET /api/v1/license, public): the server runs on its organization's 14-day trial key. Null on a
 * connected server, in mock mode, and until the answer arrives.
 */
export interface TrialStatus {
  expires_at: number
  ended: boolean
}

/** Whole days left, at least 1 while the trial runs; 0 once it ended. */
export function trialDaysLeft(trial: TrialStatus, now: number = Date.now()): number {
  if (trial.ended || trial.expires_at <= now) return 0
  return Math.max(1, Math.ceil((trial.expires_at - now) / 86_400_000))
}

export function useTrialStatus() {
  const trial = ref<TrialStatus | null>(null)
  onMounted(async () => {
    if (useRuntimeConfig().public.mockMode === true) return
    try {
      // The header every console call carries (the API's CSRF rule for state changes; reads send it too).
      const response = await fetch(`${String(useRuntimeConfig().public.apiBase ?? '')}/api/v1/license`, { credentials: 'same-origin', headers: { 'X-Requested-With': 'joobqui' } })
      if (!response.ok) return
      const body = await response.json() as { trial?: TrialStatus | null }
      trial.value = body.trial ?? null
    }
    catch {
      trial.value = null
    }
  })
  return trial
}
