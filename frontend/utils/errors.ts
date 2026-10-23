import { toast } from 'vue-sonner'
import { ApiError } from '~/types/api'

export const FORBIDDEN_ROLE_MESSAGE = 'You need the operator role for that'

/** What to tell the user about a failed action: a refused role gets one fixed sentence, anything else the caller's title plus the error's message. */
export function failureMessage(title: string, error: unknown): { title: string; description?: string } {
  if (error instanceof ApiError && error.forbiddenRole) return { title: FORBIDDEN_ROLE_MESSAGE }
  return { title, description: error instanceof Error ? error.message : undefined }
}

export function toastFailure(title: string, error: unknown) {
  const { title: t, description } = failureMessage(title, error)
  toast.error(t, description ? { description } : undefined)
}
