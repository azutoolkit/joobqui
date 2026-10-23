import { ApiError } from '~/types/api'
import type { BulkProblem, BulkWorkflowRequest, BulkWorkflowResult } from '~/types/workflow'
import { MAX_BULK_IDS } from '~/types/workflow'
import type { MockWorld } from '~/mock/world'

const MAX_MATCHING = 500
const ACTIONS = ['terminate', 'cancel', 'signal', 'redrive']

const invalid = (message: string) => new ApiError('invalid_request', message, 422)

/** The mock of `POST /workflows/bulk`: the same rules and outcomes as the server, on the simulated world. */
export function bulkWorkflows(world: MockWorld, request: BulkWorkflowRequest, now: number): BulkWorkflowResult {
  if (!ACTIONS.includes(request.action)) throw invalid(`action must be one of ${ACTIONS.join(', ')}`)
  if (request.action === 'signal' && !request.signal) throw invalid('signal is required for the signal action')

  let ids: string[]
  let truncated = false
  if (request.all_matching) {
    if (request.ids) throw invalid('ids and all_matching cannot be combined')
    const limit = request.limit
    if (!limit || limit < 1 || limit > MAX_MATCHING) throw invalid(`limit is required with all_matching (1 to ${MAX_MATCHING})`)
    if (!request.status && !request.name && !request.search) throw invalid('all_matching needs at least one of status, name, search')
    const found = world.listWorkflows({ status: request.status, name: request.name, search: request.search, limit: limit + 1 }).items.map((w) => w.id)
    truncated = found.length > limit
    ids = found.slice(0, limit)
  } else {
    if (!request.ids?.length) throw invalid('ids must not be empty')
    if (request.ids.length > MAX_BULK_IDS) throw invalid(`at most ${MAX_BULK_IDS} ids per call`)
    if (request.status || request.name || request.search || request.limit) throw invalid('status, name, search and limit go with all_matching')
    ids = [...new Set(request.ids)]
  }

  const exists = (id: string) => {
    try {
      world.getWorkflow(id)
      return true
    } catch {
      return false
    }
  }
  const result: BulkWorkflowResult = { action: request.action, dry_run: request.dry_run === true, matched: ids.length, truncated, ids, succeeded: 0, missing: [], conflicted: [], failed: [], unattempted: [] }
  if (result.dry_run) {
    result.ids = ids.filter(exists)
    result.missing = ids.filter((id) => !result.ids.includes(id))
    result.matched = result.ids.length
    return result
  }

  for (const id of ids) {
    try {
      if (request.action === 'terminate') world.terminate(id, request.reason, now)
      else if (request.action === 'cancel') world.cancel(id, request.reason, now)
      else if (request.action === 'signal') world.signal(id, request.signal as string, request.payload, now)
      else world.redriveWorkflow(id, now)
      result.succeeded++
    } catch (e) {
      const problem: BulkProblem = { id, reason: e instanceof Error ? e.message : 'Failed' }
      const status = e instanceof ApiError ? e.status : 0
      if (status === 404) result.missing.push(id)
      else if (status === 409) result.conflicted.push(problem)
      else result.failed.push(problem)
    }
  }
  return result
}
