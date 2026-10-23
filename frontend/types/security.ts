/** Whether the signed-in account has two-factor authentication, and how many recovery codes it has left. */
export interface MfaStatus {
  enabled: boolean
  recovery_codes: number
  /** Its role must have two-factor authentication (`JOOBQUI_MFA_REQUIRED_ROLES`), so it cannot be turned off. */
  required: boolean
  /** A secret was asked for but not confirmed yet. */
  pending_setup: boolean
}

/** What an authenticator app needs, shown once: the secret to type in and the `otpauth://` address a QR code carries. */
export interface MfaSetup {
  secret: string
  uri: string
}

export interface MfaReset {
  reset: boolean
  /** False when the account's sessions could not be ended (they may stay open until they expire). */
  sessions_ended: boolean
}
