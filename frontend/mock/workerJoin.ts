import { ApiError } from '~/types/api'
import type { CreatedWorkerJoinToken, NewWorkerJoinToken, WorkerJoinToken } from '~/types/workerJoin'

const NAME = /^[\w .@-]{1,64}$/
const DAY = 86_400_000

/** Settings → Workers against an in-browser server: the same rules as `Resources::WorkerJoin`. */
export class MockWorkerJoin {
  private tokens: WorkerJoinToken[] = []
  private next = 1

  constructor(private readonly now: () => number) {
    const at = now()
    this.tokens.push({ id: this.next++, name: 'edge-eu-1', hint: '3f9a', created_by: 'admin@example.com', created_at: at - 9 * DAY, expires_at: null, last_used_at: at - 40_000, last_used_from: '10.0.4.17', revoked_at: null, status: 'active' })
  }

  private fresh(t: WorkerJoinToken): WorkerJoinToken {
    const status = t.revoked_at ? 'revoked' : t.expires_at && t.expires_at <= this.now() ? 'expired' : 'active'
    return { ...t, status }
  }

  list(): WorkerJoinToken[] {
    return [...this.tokens].reverse().map((t) => this.fresh(t))
  }

  create(input: NewWorkerJoinToken): CreatedWorkerJoinToken {
    const name = input.name.trim()
    if (!NAME.test(name)) throw new ApiError('invalid_request', 'name must be 1 to 64 letters, digits, spaces, dots, @ or hyphens', 422)
    const days = input.expires_in_days
    if (days !== undefined && (!Number.isInteger(days) || days < 1 || days > 365)) throw new ApiError('invalid_request', 'expires_in_days must be from 1 to 365', 422)
    if (this.list().filter((t) => t.status === 'active').length >= 50) throw new ApiError('conflict', 'At most 50 join tokens can be active at once; revoke one first.', 409)
    const bytes = new Uint8Array(32)
    crypto.getRandomValues(bytes)
    const secret = 'jq_join_' + Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('')
    const token: WorkerJoinToken = { id: this.next++, name, hint: secret.slice(8, 12), created_by: 'demo', created_at: this.now(), expires_at: days ? this.now() + days * DAY : null, last_used_at: null, last_used_from: null, revoked_at: null, status: 'active' }
    this.tokens.push(token)
    return { token, secret, url: 'https://jobs.example.com' }
  }

  revoke(id: number): WorkerJoinToken {
    const index = this.tokens.findIndex((t) => t.id === id)
    if (index < 0) throw new ApiError('not_found', 'No such join token', 404)
    const t = this.tokens[index]!
    this.tokens[index] = { ...t, revoked_at: t.revoked_at ?? this.now() }
    return this.fresh(this.tokens[index]!)
  }
}
