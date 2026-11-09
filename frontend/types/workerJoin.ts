/** A join token of workers (`GET /api/v1/worker-join-tokens`): never the token, only its first characters. Times are unix ms. */
export interface WorkerJoinToken {
  id: number
  name: string
  /** The first characters after `jq_join_`, to recognise it. */
  hint: string
  created_by: string
  created_at: number
  expires_at: number | null
  last_used_at: number | null
  /** The address the token was last used from. */
  last_used_from: string | null
  revoked_at: number | null
  status: 'active' | 'expired' | 'revoked'
}

/** What creating one answers: the token itself, this one time, and the server's public address (null when it has none). */
export interface CreatedWorkerJoinToken {
  token: WorkerJoinToken
  secret: string
  url: string | null
}

export interface NewWorkerJoinToken {
  name: string
  /** 1 to 365; absent: the token does not expire. */
  expires_in_days?: number
}
