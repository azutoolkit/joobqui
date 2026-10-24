import { ApiError, type Role } from '~/types/api'
import type { BuildStatus, WorkflowBuild } from '~/types/workflow'
import type { BuildSet, BuildSets, PinnedSet, PromoteResult, RepinRequest, RepinResult, RunRepinRequest, RunRepinResult } from '~/types/workflowFeatures'
import type { MockWorkflowFeatures } from './workflowFeatures'

interface SetState {
  set: string
  builds: string[]
  workers: number
  backlog: number
  /** Open runs pinned to the set that the mock does not list one by one (so a bulk re-pin has something to move). */
  extra: number
}

const BUILD_ID = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/
const WORKFLOW = /^[\w-]+$/

const needAdmin = (role: Role) => {
  if (role !== 'admin') throw new ApiError('forbidden_role', 'This needs the admin role.', 403)
}

/**
 * The mock's worker builds: three compatibility sets (an old one nobody runs any more, the current one, and a new one nobody
 * promoted yet), which of them new runs start on, and the pinned runs. A run's pin lives in `MockWorkflowFeatures`.
 */
export class MockBuilds {
  private readonly sets: SetState[] = [
    { set: 's-2026-09', builds: ['2026-09-30.a'], workers: 0, backlog: 4, extra: 230 },
    { set: 's-2026-10', builds: ['2026-10-12.a', '2026-10-19.b'], workers: 3, backlog: 2, extra: 14 },
    { set: 's-2026-10c', builds: ['2026-10-22.c'], workers: 1, backlog: 0, extra: 0 },
  ]

  /** Workflow name (or `*`) to the set its new runs start on. */
  private readonly defaults = new Map<string, string>([['*', 's-2026-10'], ['invoice-sync', 's-2026-10']])

  constructor(private readonly features: MockWorkflowFeatures, _now: () => number) {
    features.builds = this
  }

  /** A set by one of its registered builds; a set id also works where the server accepts it (`allowSet`: draining a retired build's set). */
  private setOf(build: string, allowSet = false): SetState | undefined {
    if (build === '') return undefined
    return this.sets.find((s) => s.builds.includes(build) || (allowSet && s.set === build))
  }

  private realPinned(set: string): number {
    return this.features.pinnedOpen().filter((r) => r.build.set === set).length
  }

  private pinnedCount(s: SetState): number {
    return s.extra + this.realPinned(s.set)
  }

  private view(s: SetState, current: string | undefined): BuildSet {
    return {
      set: s.set, builds: [...s.builds], default_for: [...this.defaults].filter(([, set]) => set === s.set).map(([w]) => w).sort(),
      current: s.set === current, pinned: this.pinnedCount(s), workers: s.workers, backlog: s.backlog, stalled: s.backlog > 0 && s.workers === 0,
    }
  }

  list(workflow?: string): BuildSets {
    if (workflow !== undefined && workflow !== '*' && !WORKFLOW.test(workflow)) throw new ApiError('invalid', 'workflow must be a workflow name or *', 422)
    const current = (workflow ? this.defaults.get(workflow) : undefined) ?? this.defaults.get('*')
    const items = this.sets.filter((s) => s.builds.length > 0 || this.pinnedCount(s) > 0).map((s) => this.view(s, current)).sort((a, b) => Number(b.current) - Number(a.current) || a.set.localeCompare(b.set))
    return { items, truncated: false }
  }

  pinned(): { items: PinnedSet[] } {
    return { items: this.sets.map((s) => ({ set: s.set, pinned: this.pinnedCount(s) })).filter((p) => p.pinned > 0) }
  }

  /** What a run's detail says about the workers of its build. */
  statusOf(build: WorkflowBuild | null, open: boolean): BuildStatus | null {
    const s = build ? this.sets.find((x) => x.set === build.set) : undefined
    return s ? { workers: s.workers, backlog: s.backlog, waiting: open && s.workers === 0 } : null
  }

  /** The pin a new run gets: the named build's, else the one its workflow's default set was last given. */
  resolveStart(workflow: string, build: string | undefined): WorkflowBuild | null {
    if (build !== undefined) {
      if (!BUILD_ID.test(build)) throw new ApiError('invalid', 'build is not a build id', 422)
      const s = this.setOf(build)
      if (!s || !s.builds.includes(build)) throw new ApiError('invalid', `Build "${build}" is not registered`, 422)
      return { set: s.set, id: build }
    }
    const s = this.sets.find((x) => x.set === (this.defaults.get(workflow) ?? this.defaults.get('*')))
    return s && s.builds.length ? { set: s.set, id: s.builds[s.builds.length - 1]! } : null
  }

  promote(build: string, workflow: string, role: Role): PromoteResult {
    needAdmin(role)
    if (!BUILD_ID.test(build)) throw new ApiError('invalid', 'build is not a build id', 422)
    const s = this.sets.find((x) => x.builds.includes(build))
    if (!s) throw new ApiError('not_found', `Build "${build}" is not registered`, 404)
    if (workflow !== '*' && !this.features.workflowNames().includes(workflow)) throw new ApiError('invalid', `Workflow "${workflow}" is not registered`, 422)
    this.defaults.set(workflow, s.set)
    // Promoting puts the build at the end of its set: it is the one the set pins new runs to.
    s.builds = [...s.builds.filter((b) => b !== build), build]
    return { build, set: s.set, workflow }
  }

  retire(build: string, force: boolean, role: Role): void {
    needAdmin(role)
    const s = this.sets.find((x) => x.builds.includes(build))
    if (!s) throw new ApiError('not_found', `Build "${build}" is not registered`, 404)
    const pinned = this.pinnedCount(s)
    const defaultFor = [...this.defaults].find(([, set]) => set === s.set)?.[0] ?? null
    const isDefault = [...this.defaults.values()].includes(s.set)
    if (s.builds.length === 1 && (isDefault || (pinned > 0 && !force))) {
      throw new ApiError('build_in_use', `Build "${build}" is the last of its set and the set is in use`, 409, { pinned, workflow: defaultFor })
    }
    s.builds = s.builds.filter((b) => b !== build)
    if (s.builds.length === 0) for (const [w, set] of [...this.defaults]) if (set === s.set) this.defaults.delete(w)
  }

  /** Moves up to `limit` open runs off the set of `build`. Real runs first, then the ones the mock only counts. */
  repin(build: string, request: RepinRequest, role: Role): RepinResult {
    needAdmin(role)
    const from = this.setOf(build, true)
    if (!from) throw new ApiError('not_found', `Build "${build}" is not registered`, 404)
    const limit = request.limit ?? 100
    if (!Number.isInteger(limit) || limit < 1 || limit > 200) throw new ApiError('invalid', 'limit must be from 1 to 200', 422)
    let toSet: SetState | undefined
    if (request.to !== undefined) {
      toSet = this.sets.find((s) => s.builds.includes(request.to!)) // a build, never a set id
      if (!toSet) throw new ApiError('invalid', `Build "${request.to}" is not registered`, 422)
    }
    let moved = 0
    let skipped = 0
    const target = (name: string): WorkflowBuild | null => {
      const set = toSet ?? this.sets.find((s) => s.set === (this.defaults.get(name) ?? this.defaults.get('*')))
      return set && set.set !== from.set && set.builds.length ? { set: set.set, id: request.to ?? set.builds[set.builds.length - 1]! } : null
    }
    for (const run of this.features.pinnedOpen().filter((r) => r.build.set === from.set)) {
      if (moved >= limit) break
      const next = target(run.name)
      if (!next) {
        skipped++
        continue
      }
      this.features.setBuild(run.id, next)
      moved++
    }
    const dest = target('*')
    if (dest && moved < limit && from.extra > 0) {
      const n = Math.min(limit - moved, from.extra)
      from.extra -= n
      const to = this.sets.find((s) => s.set === dest.set)!
      to.extra += n
      moved += n
    }
    return { from: build, to: request.to ?? null, moved, skipped, remaining: this.pinnedCount(from) }
  }

  repinRun(id: string, request: RunRepinRequest, role: Role): RunRepinResult {
    needAdmin(role)
    const run = this.features.runInfo(id)
    if (!run) throw new ApiError('not_found', `workflow "${id}" does not exist`, 404)
    if (!run.open) throw new ApiError('conflict', 'The workflow has already finished', 409)
    let next: WorkflowBuild | null
    if (request.build !== undefined) {
      const s = this.sets.find((x) => x.builds.includes(request.build!))
      if (!s) throw new ApiError('invalid', `Build "${request.build}" is not registered`, 422)
      next = { set: s.set, id: request.build }
    } else {
      next = this.resolveStart(run.name, undefined)
      if (!next) throw new ApiError('conflict', 'The workflow has no default build to move to', 409)
    }
    if (run.build?.set === next.set && run.build.id === next.id) return { id: run.id, moved: false, build: run.build }
    this.features.setBuild(run.id, next)
    return { id: run.id, moved: true, build: next }
  }
}
