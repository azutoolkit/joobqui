import { toast } from 'vue-sonner'
import { ApiError } from '~/types/api'

/** Used when the server's own words do not name a role. */
export const FORBIDDEN_ROLE_MESSAGE = 'Your role does not allow that'

/** What to tell the user about a failed action: a refused role gets one fixed sentence, anything else the caller's title plus the error's message. */
export function failureMessage(title: string, error: unknown): { title: string; description?: string } {
  // The server says which role it needs ("This needs the admin role."): an admin-only action must not tell the user to be an operator.
  if (error instanceof ApiError && error.forbiddenRole) return { title: /\brole\b/i.test(error.message) ? error.message.replace(/\.$/, '') : FORBIDDEN_ROLE_MESSAGE }
  // The plan does not include what was asked (`audit_export_upgrade_required`, `sso_upgrade_required`): say so, not "failed".
  if (error instanceof ApiError && /_upgrade_required$/.test(error.code)) return { title: 'Not included in your plan', description: 'Upgrade at app.joobq.io to use it.' }
  return { title, description: error instanceof Error ? error.message : undefined }
}

export function toastFailure(title: string, error: unknown) {
  const { title: t, description } = failureMessage(title, error)
  toast.error(t, description ? { description } : undefined)
}
