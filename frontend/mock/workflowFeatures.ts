import { ApiError } from '~/types/api'
import type { WorkflowListQuery, WorkflowPage } from '~/services/api/contract'
import type { AttributeValue, AttributeValues, StartWorkflowRequest, HistoryEvent, ScopeStatus, StepView, WorkflowBuild, WorkflowDetail, WorkflowScope, WorkflowSummary, WorkflowUpdate } from '~/types/workflow'
import { maskReason } from '~/utils/workflowOps'
import { SCENARIOS } from './scenarios'
import type { MockBuilds } from './workflowBuilds'
import {
  DEFAULT_ATTRIBUTE_LIMITS, type AttributeCatalog, type AttributeDef, type AttributeType, type MigrateRequest, type MigrateResult, type ReplayResult, type RunChain,
  type UpdateOutcome, type UpdateRequest, type UpsertAttributes, type UpsertResult, type WorkflowRetention,
} from '~/types/workflowFeatures'
import { ATTRIBUTE_NAME, parseTime } from '~/utils/attributes'
import { UPDATE_ID } from '~/utils/workflowLifecycle'
import type { MockWorld } from './world'

const HOUR = 3_600_000
const MIN = 60_000
const MAX_SCAN = DEFAULT_ATTRIBUTE_LIMITS.max_scan

const CATALOG: AttributeDef[] = [
  { name: 'api_token', type: 'keyword', system: false, masked: true },
  { name: 'card_ref', type: 'keyword', system: false, masked: false },
  { name: 'customer', type: 'keyword', system: false, masked: false },
  { name: 'due', type: 'time', system: false, masked: false },
  { name: 'priority', type: 'int', system: false, masked: false },
  { name: 'region', type: 'keyword', system: false, masked: false },
  { name: 'schedule_id', type: 'keyword', system: true, masked: false },
  { name: 'scheduled_at', type: 'time', system: true, masked: false },
  { name: 'total', type: 'float', system: false, masked: false },
  { name: 'urgent', type: 'bool', system: false, masked: false },
]
const CUSTOMERS = ['acme', 'acme-eu', 'globex', 'initech', 'umbrella', 'hooli']
const REGIONS = ['eu', 'us', 'apac']

const hash = (s: string) => [...s].reduce((h, c) => (Math.imul(h, 31) + c.charCodeAt(0)) >>> 0, 7)

interface Synth {
  detail: WorkflowDetail
  events: HistoryEvent[]
  updates: Map<string, WorkflowUpdate>
  /** Updates still "running": the answer arrives at `doneAt`. */
  pending: Map<string, { doneAt: number; outcome: UpdateOutcome }>
  latestHash: string
  /** The recorded history disagrees with the code deployed now (a replay shows where). */
  diverges?: HistoryEvent[]
}

const step = (id: string, status: StepView['status'], kind: StepView['kind'] = 'activity', deps: string[] = []): StepView => ({
  id, kind, status, depends_on: deps, attempt: status === 'pending' ? 0 : 1, activity: kind === 'activity' ? id.replace(/(^|_)(\w)/g, (_, __, c: string) => c.toUpperCase()) : null,
  signal: kind === 'signal' ? 'approve' : null, child_id: null, input: null, output: null, error: null, started_at: null, closed_at: null, compensated: false, max_attempts: 3,
})

/** The mock's view of the search-attribute, run-chain, replay, migration and update features, layered on the simulated world. */
export class MockWorkflowFeatures {
  private readonly attrs = new Map<string, AttributeValues>()
  private readonly synths = new Map<string, Synth>()
  private readonly registered: AttributeDef[] = CATALOG.map((d) => ({ ...d }))
  private readonly migrated = new Set<string>()
  /** The pins of runs of the simulated world (a synthetic run keeps its own in its detail). */
  private readonly pins = new Map<string, WorkflowBuild>()
  /** Set by the mock driver: pinning needs to know the builds. */
  builds: MockBuilds | null = null

  constructor(private readonly world: MockWorld, private readonly now: () => number) {
    this.seedSynthetics(now())
  }

  has(id: string): boolean {
    return this.synths.has(id)
  }

  // ---- builds and pins -----------------------------------------------------------------------------------

  /** Every registered workflow name (the simulated ones and the synthetic ones). */
  workflowNames(): string[] {
    return [...new Set([...SCENARIOS.map((s) => s.name), ...[...this.synths.values()].map((s) => s.detail.name)])].sort()
  }

  buildOf(id: string): WorkflowBuild | null {
    const synth = this.synths.get(id)
    return synth ? (synth.detail.build ?? null) : (this.pins.get(id) ?? null)
  }

  /** The run a re-pin acts on (the open run of a chain), or null for an unknown id. */
  runInfo(id: string): { id: string; name: string; open: boolean; build: WorkflowBuild | null } | null {
    const synth = this.synths.get(id)
    if (synth) {
      const tail = this.synths.get(this.openTail(id)) ?? synth
      return { id: tail.detail.id, name: tail.detail.name, open: tail.detail.status === 'running', build: tail.detail.build ?? null }
    }
    try {
      const d = this.world.getWorkflow(id)
      return { id, name: d.name, open: d.status === 'running' || d.status === 'pending', build: this.pins.get(id) ?? null }
    } catch {
      return null
    }
  }

  /** The open runs that are pinned. */
  pinnedOpen(): { id: string; name: string; build: WorkflowBuild }[] {
    const out: { id: string; name: string; build: WorkflowBuild }[] = []
    for (const s of this.synths.values()) if (s.detail.status === 'running' && s.detail.build) out.push({ id: s.detail.id, name: s.detail.name, build: s.detail.build })
    for (const [id, build] of this.pins) {
      const info = this.runInfo(id)
      if (info?.open && !this.synths.has(id)) out.push({ id, name: info.name, build })
    }
    return out
  }

  /** Pins an open run (`null` unpins) and records `build_pinned`. */
  setBuild(id: string, build: WorkflowBuild | null): void {
    const synth = this.synths.get(id)
    const previous = this.buildOf(id)
    if (synth) {
      synth.detail.build = build
      this.append(synth, 'build_pinned', null, { build_set: build?.set ?? null, build_id: build?.id ?? null, previous_set: previous?.set ?? null })
    } else if (build) this.pins.set(id, build)
    else this.pins.delete(id)
  }

  // ---- attributes -----------------------------------------------------------------------------------------

  catalog(): AttributeCatalog {
    return { items: [...this.registered].sort((a, b) => a.name.localeCompare(b.name)), limits: DEFAULT_ATTRIBUTE_LIMITS }
  }

  register(name: string, type: AttributeType): AttributeDef {
    if (!ATTRIBUTE_NAME.test(name)) throw new ApiError('invalid', 'attribute name must match [a-z][a-z0-9_]{0,47}', 422)
    const existing = this.registered.find((d) => d.name === name)
    if (existing) {
      if (existing.type !== type) throw new ApiError('conflict', `attribute "${name}" is already registered as ${existing.type}`, 409)
      return existing
    }
    if (this.registered.length >= DEFAULT_ATTRIBUTE_LIMITS.max_registered) throw new ApiError('invalid', 'too many attribute names are registered', 422)
    const def: AttributeDef = { name, type, system: false, masked: /pass|token|secret|key|auth|cookie|credential/.test(name) }
    this.registered.push(def)
    return def
  }

  /** A run started with `search_attributes`: every name registered, every value of its type. */
  startWith(request: StartWorkflowRequest, start: () => WorkflowSummary): WorkflowSummary {
    const given = request.search_attributes ?? {}
    const checked: AttributeValues = {}
    const pin = this.builds ? this.builds.resolveStart(request.name, request.build) : null
    for (const [name, value] of Object.entries(given)) {
      const def = this.registered.find((d) => d.name === name)
      if (!def) throw new ApiError('invalid', `attribute "${name}" is not registered`, 422)
      if (def.system) throw new ApiError('invalid', `attribute "${name}" is set by the engine`, 422)
      checked[name] = this.coerce(def, value)
    }
    const started = start()
    if (Object.keys(checked).length) this.attrs.set(started.id, { ...this.attributesOf(started.id, started), ...checked })
    if (pin && !this.pins.has(started.id)) this.pins.set(started.id, pin)
    return this.decorate(started)
  }

  private attributesOf(id: string, summary?: WorkflowSummary): AttributeValues {
    const synth = this.synths.get(id)
    if (synth) return synth.detail.attributes ?? {}
    let a = this.attrs.get(id)
    if (!a) {
      const h = hash(id)
      a = { customer: CUSTOMERS[h % CUSTOMERS.length]!, region: REGIONS[(h >>> 3) % REGIONS.length]!, total: Math.round(((h % 90_000) / 100 + 20) * 100) / 100, priority: (h % 5) + 1, urgent: h % 7 === 0 }
      if (h % 9 === 0) a.card_ref = '[encrypted]'
      if (h % 4 === 0 && summary) a.due = summary.started_at + (3 + (h % 10)) * 24 * HOUR
      this.attrs.set(id, a)
    }
    return a
  }

  private coerce(def: AttributeDef, value: unknown): AttributeValue {
    const bad = (message: string): never => {
      throw new ApiError('invalid', `attribute "${def.name}" ${message}`, 422)
    }
    switch (def.type) {
      case 'keyword':
        return typeof value === 'string' && new TextEncoder().encode(value).length <= 256 ? value : bad('must be text of at most 256 bytes')
      case 'int':
        return typeof value === 'number' && Number.isInteger(value) && Math.abs(value) <= 2 ** 53 ? value : bad('must be a whole number')
      case 'float':
        return typeof value === 'number' && Number.isFinite(value) ? value : bad('must be a number')
      case 'bool':
        return typeof value === 'boolean' ? value : bad('must be true or false')
      case 'time': {
        const ms = typeof value === 'number' ? value : typeof value === 'string' ? parseTime(value) : null
        return ms === null ? bad('must be a time (epoch ms or RFC 3339)') : ms
      }
    }
  }

  upsert(id: string, change: UpsertAttributes): UpsertResult {
    const synth = this.synths.get(id)
    const target = synth ? this.openTail(id) : id
    const detail = target === id && !synth ? this.world.getWorkflow(id) : this.synths.get(target)?.detail
    if (!detail) throw new ApiError('not_found', `workflow "${id}" does not exist`, 404)
    if (detail.status !== 'running' && detail.status !== 'pending') throw new ApiError('conflict', `workflow is ${detail.status}; only an open run can change its attributes`, 409)
    const next: AttributeValues = { ...this.attributesOf(target, detail) }
    for (const [name, value] of Object.entries(change.set ?? {})) {
      const def = this.registered.find((d) => d.name === name)
      if (!def) throw new ApiError('invalid', `attribute "${name}" is not registered`, 422)
      if (def.system) throw new ApiError('invalid', `attribute "${name}" is set by the engine`, 422)
      next[name] = this.coerce(def, value)
    }
    for (const name of change.remove ?? []) {
      if (this.registered.find((d) => d.name === name)?.system) throw new ApiError('invalid', `attribute "${name}" is set by the engine`, 422)
      delete next[name]
    }
    if (Object.keys(next).length > DEFAULT_ATTRIBUTE_LIMITS.max_per_workflow) throw new ApiError('invalid', 'a run holds at most 20 attributes', 422)
    const masked = (v: AttributeValue, n: string) => (this.registered.find((d) => d.name === n)?.masked ? '[redacted]' : v)
    const synthTarget = this.synths.get(target)
    if (synthTarget) {
      synthTarget.detail.attributes = next
      this.append(synthTarget, 'search_attributes_upserted', null, {
        set: Object.fromEntries(Object.entries(change.set ?? {}).map(([n, v]) => [n, masked(next[n] ?? v, n)])), remove: change.remove ?? [],
      })
    } else this.attrs.set(target, next)
    return { id: target, attributes: Object.fromEntries(Object.entries(next).map(([n, v]) => [n, masked(v, n)])) }
  }

  // ---- listing --------------------------------------------------------------------------------------------

  decorate(summary: WorkflowSummary): WorkflowSummary {
    const synth = this.synths.get(summary.id)
    if (synth) return this.summaryOf(synth)
    return { ...summary, attributes: this.attributesOf(summary.id, summary), run: 1, root_id: summary.id, continued_from: null, continued_to: null, schedule: null, build: this.pins.get(summary.id) ?? null }
  }

  list(query: WorkflowListQuery = {}): WorkflowPage {
    const { eq = [], range = [], prefix = [], cursor, limit = 50, ...rest } = query
    const conditions = eq.length + range.length + prefix.length
    if (rest.build && conditions > 0) throw new ApiError('invalid', '"build" cannot be combined with attribute filters', 422)
    if (conditions > DEFAULT_ATTRIBUTE_LIMITS.max_conditions) throw new ApiError('invalid', 'at most 8 attribute conditions', 422)
    if (conditions > 0 && rest.search) throw new ApiError('invalid', '"search" cannot be combined with attribute filters', 422)
    const tests = [...eq.map((c) => this.condition('eq', c)), ...range.map((c) => this.condition('range', c)), ...prefix.map((c) => this.condition('prefix', c))]

    const base = this.world.listWorkflows({ ...rest, cursor: undefined, limit: 1000 }).items.map((w) => this.decorate(w))
    const synthetic = [...this.synths.values()]
      .map((s) => this.summaryOf(s))
      .filter((w) => (!rest.status || w.status === rest.status) && (!rest.name || w.name === rest.name) && (!rest.search || `${w.id} ${w.name}`.toLowerCase().includes(rest.search.toLowerCase())))
    const wanted = rest.build
    const all = [...base, ...synthetic].filter((w) => !wanted || w.build?.id === wanted || w.build?.set === wanted).sort((a, b) => b.started_at - a.started_at)
    const hits = tests.length ? all.filter((w) => tests.every((t) => t(w.attributes ?? {}))) : all

    const start = cursor ? Number(cursor) : 0
    const end = start + limit
    const page: WorkflowPage = { items: hits.slice(start, end), next_cursor: end < hits.length ? String(end) : null }
    if (tests.length) Object.assign(page, { matched: Math.min(hits.length, MAX_SCAN), truncated: all.length > MAX_SCAN })
    return page
  }

  /** One `name:value` condition as a test over a run's attributes; 422 for a name or type that does not fit, as the server does. */
  private condition(op: 'eq' | 'range' | 'prefix', text: string): (a: AttributeValues) => boolean {
    const colon = text.indexOf(':')
    const name = text.slice(0, colon)
    const rest = text.slice(colon + 1)
    const def = this.registered.find((d) => d.name === name)
    if (colon < 1 || !def) throw new ApiError('invalid', `attribute "${name}" is not registered`, 422)
    if (def.masked) throw new ApiError('invalid', `attribute "${name}" is hidden and cannot be searched`, 422)
    const suits = op === 'eq' || (op === 'prefix' && def.type === 'keyword') || (op === 'range' && ['int', 'float', 'time'].includes(def.type))
    if (!suits) throw new ApiError('invalid', `"${op}" does not suit the ${def.type} attribute "${name}"`, 422)
    const read = (t: string): string | number | boolean => {
      if (def.type === 'keyword') return t
      if (def.type === 'bool') return t === 'true'
      if (def.type === 'time') return parseTime(t) ?? (() => { throw new ApiError('invalid', `"${t}" is not a time`, 422) })()
      const n = Number(t)
      if (t.trim() === '' || Number.isNaN(n)) throw new ApiError('invalid', `"${t}" is not a number`, 422)
      return n
    }
    if (op === 'range') {
      const dots = rest.indexOf('..')
      if (dots < 0) throw new ApiError('invalid', 'a range needs "..": from..to', 422)
      const lo = rest.slice(0, dots) === '' ? null : (read(rest.slice(0, dots)) as number)
      const hi = rest.slice(dots + 2) === '' ? null : (read(rest.slice(dots + 2)) as number)
      return (a) => typeof a[name] === 'number' && (lo === null || (a[name] as number) >= lo) && (hi === null || (a[name] as number) <= hi)
    }
    const want = read(rest)
    return op === 'eq' ? (a) => a[name] === want : (a) => typeof a[name] === 'string' && (a[name] as string).startsWith(String(want))
  }

  // ---- detail, history, runs -----------------------------------------------------------------------------

  detail(id: string): WorkflowDetail {
    const synth = this.synths.get(id)
    if (synth) return { ...synth.detail, updates: [...synth.updates.values()], build_status: this.builds?.statusOf(synth.detail.build ?? null, synth.detail.status === 'running') ?? null }
    const base = this.world.getWorkflow(id)
    const h = hash(id)
    const build = this.pins.get(id) ?? null
    return {
      ...base, attributes: this.attributesOf(id, base), run: 1, root_id: id, continued_from: null, continued_to: null, schedule: null,
      updates: [], versions: h % 3 === 0 ? { 'add-fraud-check': 2 } : {}, build, scopes: [], build_status: this.builds?.statusOf(build, base.status === 'running' || base.status === 'pending') ?? null,
    }
  }

  history(id: string, afterSeq = 0, limit = 500): HistoryEvent[] | null {
    const synth = this.synths.get(id)
    return synth ? synth.events.filter((e) => e.seq > afterSeq).slice(0, limit) : null
  }

  runs(id: string): RunChain {
    const synth = this.synths.get(id)
    if (!synth) {
      const d = this.world.getWorkflow(id)
      return { items: [{ id, run: 1, status: d.status, started_at: d.started_at, closed_at: d.closed_at, current: true }], truncated: false }
    }
    const root = synth.detail.root_id ?? id
    const members = [...this.synths.values()].filter((s) => s.detail.root_id === root).sort((a, b) => (a.detail.run ?? 1) - (b.detail.run ?? 1))
    const last = members[members.length - 1]
    return {
      items: members.map((s) => ({ id: s.detail.id, run: s.detail.run ?? 1, status: s.detail.status, started_at: s.detail.started_at, closed_at: s.detail.closed_at, current: s === last })),
      truncated: false,
    }
  }

  private openTail(id: string): string {
    const items = this.runs(id).items
    return items[items.length - 1]?.id ?? id
  }

  continueAsNew(id: string, input: unknown): WorkflowSummary {
    const synth = this.synths.get(id)
    if (!synth) {
      const d = this.world.getWorkflow(id)
      if (d.status !== 'running' && d.status !== 'pending') throw new ApiError('conflict', `workflow is ${d.status}; only an open run can continue as new`, 409)
      throw new ApiError('conflict', 'the run has activities running; wait for them or cancel the run before continuing as new', 409)
    }
    const d = synth.detail
    if (d.status === 'continued_as_new') throw new ApiError('conflict', `run ${d.id} already continued as ${d.continued_to}`, 409)
    if (d.status !== 'running') throw new ApiError('conflict', `workflow is ${d.status}; only an open run can continue as new`, 409)
    const root = d.root_id ?? d.id
    const run = (d.run ?? 1) + 1
    const newId = `${root}--r${run}`
    const at = this.now()
    const nextInput = input === undefined ? d.input : input
    const next = this.build(newId, d.name, { status: 'running', started: at, input: nextInput, attributes: { ...(d.attributes ?? {}) }, run, root, from: d.id, hash: synth.latestHash, latest: synth.latestHash })
    this.synths.set(newId, next)
    d.status = 'continued_as_new'
    d.closed_at = at
    d.continued_to = newId
    this.append(synth, 'workflow_continued_as_new', null, { new_run_id: newId, name: d.name, input: nextInput, signals: [], run, root_id: root, updates: [] })
    return this.summaryOf(next)
  }

  // ---- commands on synthetic runs ----------------------------------------------------------------------------------

  /** Re-drive of a run that continued as new is refused; terminate and cancel go to the chain's open run instead. */
  redrive(id: string): never {
    const s = this.synths.get(id)
    if (s?.detail.status === 'continued_as_new') throw new ApiError('conflict', 'A run that continued as new cannot be re-driven', 409)
    throw new ApiError('conflict', 'the mock cannot re-drive a run of this workflow', 409)
  }

  closeSynthetic(id: string, kind: 'terminate' | 'cancel'): boolean {
    const asked = this.synths.get(id)
    if (!asked) return false
    // Sent to any run of a chain, terminate and cancel act on its open run, and are refused only when the whole chain has finished.
    const s = asked.detail.status === 'continued_as_new' ? this.synths.get(this.openTail(id))! : asked
    if (s.detail.status !== 'running') throw new ApiError('conflict', `workflow is ${s.detail.status}`, 409)
    s.detail.status = kind === 'terminate' ? 'terminated' : 'cancelled'
    s.detail.closed_at = this.now()
    this.append(s, kind === 'terminate' ? 'workflow_terminated' : 'workflow_cancelled', null, { reason: kind })
    return true
  }

  signalSynthetic(id: string, name: string, payload: unknown): boolean {
    const s = this.synths.get(id)
    if (!s) return false
    if (s.detail.status !== 'running') throw new ApiError('conflict', `workflow is ${s.detail.status}`, 409)
    this.append(s, 'signal_received', null, { name, payload })
    return true
  }

  // ---- replay and migration ----------------------------------------------------------------------------------------

  replay(id: string): ReplayResult {
    const synth = this.synths.get(id)
    const detail = synth ? synth.detail : this.world.getWorkflow(id)
    const events = synth ? synth.events.length : this.world.history(id, 0, 100_000).length
    if (!synth || !synth.diverges || this.migrated.has(id)) return { ok: true, events, status: detail.status, divergence: null }
    const recorded = synth.events.find((e) => e.seq === 7) ?? null
    const expected = recorded ? { ...recorded, data: { ...recorded.data, activity: 'ApplyTieredDiscount' }, step_id: 'apply_tiered_discount' } : null
    return {
      ok: false, events, status: detail.status,
      divergence: {
        index: 6, seq: recorded?.seq ?? 7, kind: 'mismatch',
        reason: 'the history started step "apply_discount" here, but the definition registered now starts "apply_tiered_discount"',
        recorded, expected,
      },
    }
  }

  migrate(id: string, request: MigrateRequest, role: string): MigrateResult {
    if (request.force && role !== 'admin') throw new ApiError('forbidden_role', 'force needs the admin role', 403)
    const synth = this.synths.get(id)
    if (!synth && !this.world.getWorkflow(id)) throw new ApiError('not_found', `workflow "${id}" does not exist`, 404)
    const detail = synth ? synth.detail : this.world.getWorkflow(id)
    const latest = synth?.latestHash ?? detail.def_hash
    const replay = this.replay(id)
    const open = detail.status === 'running' || detail.status === 'pending'
    if (!open || detail.def_hash === latest) return { migrated: false, from: detail.def_hash, to: latest, replay: { ...replay, ok: true, divergence: null } }
    if (request.dry_run) return { migrated: false, from: detail.def_hash, to: latest, replay }
    if (!replay.ok && !request.force) return { migrated: false, from: detail.def_hash, to: latest, replay }
    const from = detail.def_hash
    detail.def_hash = latest
    if (synth) this.append(synth, 'definition_changed', null, { def_hash: latest, previous: from })
    this.migrated.add(id)
    return { migrated: true, from, to: latest, replay }
  }

  // ---- updates ------------------------------------------------------------------------------------------------------------

  update(id: string, name: string, request: UpdateRequest): UpdateOutcome {
    const synth = this.synths.get(id)
    if (!synth) {
      const d = this.world.getWorkflow(id)
      return { update_id: request.update_id ?? 'upd-mock', name, status: 'rejected', result: null, error: null, reason: d.status === 'running' ? 'unknown_update' : 'workflow_closed', message: d.status === 'running' ? `workflow ${d.name} defines no update named "${name}"` : null }
    }
    const updateId = request.update_id ?? `upd-${Math.random().toString(36).slice(2, 10)}`
    if (!UPDATE_ID.test(updateId)) throw new ApiError('invalid', 'update_id must be 1-64 letters, digits, _ or -', 422)
    if (request.timeout_ms !== undefined && (request.timeout_ms < 100 || request.timeout_ms > 30_000)) throw new ApiError('invalid', 'timeout_ms must be between 100 and 30000', 422)
    const known = this.outcomeOf(synth, updateId)
    if (known) return known
    const at = this.now()
    const input = request.input ?? null
    const reject = (reason: string, message: string | null): UpdateOutcome => {
      this.append(synth, 'update_rejected', null, { update_id: updateId, name, input, reason, message })
      synth.updates.set(updateId, { id: updateId, name, status: 'rejected', input, result: null, error: null, reason, message, accepted_at: null, closed_at: at })
      return { update_id: updateId, name, status: 'rejected', result: null, error: null, reason, message }
    }
    if (synth.detail.status !== 'running') return reject('workflow_closed', null)
    const open: Record<string, true> = { set_priority: true, slow_recalc: true, break_it: true }
    if (!open[name]) return reject('unknown_update', `workflow ${synth.detail.name} defines no update named "${name}"`)
    this.append(synth, 'update_accepted', null, { update_id: updateId, name, input })
    const accepted: WorkflowUpdate = { id: updateId, name, status: 'accepted', input, result: null, error: null, reason: null, message: null, accepted_at: at, closed_at: null }
    synth.updates.set(updateId, accepted)
    if (name === 'set_priority') {
      const priority = (input as { priority?: unknown } | null)?.priority
      if (typeof priority !== 'number' || !Number.isInteger(priority) || priority < 1 || priority > 5) {
        synth.updates.delete(updateId)
        synth.events.pop()
        return reject('validation_failed', 'priority must be a whole number from 1 to 5')
      }
      const previous = (synth.detail.attributes?.priority as number | undefined) ?? null
      synth.detail.attributes = { ...synth.detail.attributes, priority }
      return this.complete(synth, updateId, name, 'completed', { priority, previous }, null)
    }
    if (name === 'break_it') return this.complete(synth, updateId, name, 'failed', null, { type: 'PaymentGatewayError', message: 'gateway returned 502 while applying the update', retryable: true })
    // slow_recalc: needs a few seconds, so a short wait gets 202 and the console has to ask again.
    const outcome: UpdateOutcome = { update_id: updateId, name, status: 'completed', result: { recalculated: 214, took_ms: 3200 }, error: null, reason: null, message: null }
    synth.pending.set(updateId, { doneAt: at + 3200, outcome })
    if ((request.timeout_ms ?? 10_000) >= 3200) return this.complete(synth, updateId, name, 'completed', outcome.result, null)
    return { update_id: updateId, name, status: 'accepted', result: null, error: null, reason: null, message: null }
  }

  updateStatus(id: string, updateId: string): UpdateOutcome {
    const synth = this.synths.get(id)
    const found = synth && this.outcomeOf(synth, updateId)
    if (!found) throw new ApiError('not_found', `update "${updateId}" is not known for this run`, 404)
    return found
  }

  private outcomeOf(synth: Synth, updateId: string): UpdateOutcome | null {
    const pending = synth.pending.get(updateId)
    if (pending && this.now() >= pending.doneAt) {
      synth.pending.delete(updateId)
      this.complete(synth, updateId, pending.outcome.name, 'completed', pending.outcome.result, null)
    }
    const u = synth.updates.get(updateId)
    return u ? { update_id: u.id, name: u.name, status: u.status, result: u.result, error: u.error, reason: u.reason, message: u.message } : null
  }

  private complete(synth: Synth, updateId: string, name: string, status: 'completed' | 'failed', result: unknown, error: WorkflowUpdate['error']): UpdateOutcome {
    const u = synth.updates.get(updateId)!
    Object.assign(u, { status, result, error, closed_at: this.now() })
    this.append(synth, 'update_completed', null, { update_id: updateId, name, status, ...(status === 'completed' ? { result } : { error }) })
    return { update_id: updateId, name, status, result, error, reason: null, message: null }
  }

  // ---- cancellation scopes -------------------------------------------------------------------------------------------

  /** Cancels a scope of an open synthetic run: its unfinished steps end `cancelled`, completed ones with a compensation are undone, newest first. */
  cancelScope(id: string, scopeId: string, reason: string | undefined, role: string): void {
    if (role === 'viewer') throw new ApiError('forbidden_role', 'This needs the operator role.', 403)
    const synth = this.synths.get(id)
    if (!synth) {
      this.world.getWorkflow(id) // 404 for an unknown run
      throw new ApiError('not_found', `workflow "${id}" has no scope "${scopeId}"`, 404)
    }
    const d = synth.detail
    const scope = d.scopes?.find((s) => s.id === scopeId)
    if (!scope) throw new ApiError('not_found', `workflow "${id}" has no scope "${scopeId}"`, 404)
    if (reason !== undefined && [...reason].length > 500) throw new ApiError('invalid', 'reason is at most 500 characters', 422)
    if (scope.non_cancellable) throw new ApiError('scope_not_cancellable', `scope "${scopeId}" is non-cancellable cleanup and cannot be cancelled`, 422)
    if (d.status !== 'running' || d.cancel_requested) throw new ApiError('conflict', 'the workflow has finished or is being cancelled; there is nothing to cancel', 409)
    if (scope.status === 'completed' || scope.status === 'cancelled' || scope.status === 'cancelling') throw new ApiError('conflict', `scope "${scopeId}" is ${scope.status}; there is nothing to cancel`, 409)
    const masked = maskReason(reason ?? '')
    this.append(synth, 'scope_cancel_requested', null, { scope_id: scopeId, reason: masked || null, trigger: 'cancel' })
    for (const stepId of scope.steps) {
      const step = d.steps.find((x) => x.id === stepId)
      if (!step || ['completed', 'failed', 'skipped', 'cancelled'].includes(step.status)) continue
      step.status = 'cancelled'
      step.closed_at = this.now()
      this.append(synth, 'step_cancelled', stepId, { scope_id: scopeId, reason: 'scope_cancelled' })
    }
    for (const stepId of [...scope.steps].reverse()) {
      const step = d.steps.find((x) => x.id === stepId)
      if (step?.status !== 'completed') continue
      step.compensated = true
      this.append(synth, 'step_scheduled', `compensate:${stepId}`, { activity: `Undo${stepId}`, kind: 'compensation' })
      this.append(synth, 'step_completed', `compensate:${stepId}`, { output: null })
    }
    Object.assign(scope, { status: 'cancelled' as ScopeStatus, closed_at: this.now(), cancel_reason: masked || null, cancel_trigger: 'cancel' as const })
    this.append(synth, 'scope_cancelled', null, { scope_id: scopeId, compensated: true, compensation_incomplete: false })
    d.steps_done = d.steps.filter((x) => x.status === 'completed' || x.status === 'cancelled' || x.status === 'skipped').length
  }

  retention(): WorkflowRetention {
    return { enabled: true, days: 30, batch: 500, interval_minutes: 60, last_run: { at: this.now() - 25 * MIN, removed: 128 }, total_removed: 4_310 }
  }

  /** Used by the mock schedules to start runs that carry the schedule. */
  addScheduledRun(scheduleId: string, workflow: string, firedAt: number, attributes: AttributeValues, trigger: 'schedule' | 'manual' | 'backfill'): string {
    const id = `sched-${scheduleId}-${firedAt}`
    if (!this.synths.has(id)) {
      const synth = this.build(id, workflow, {
        status: 'completed', started: firedAt, input: { scheduled: true }, attributes: { ...attributes, schedule_id: scheduleId, scheduled_at: firedAt }, run: 1, root: id, from: null,
        hash: 'c0ffee12ab34', latest: 'c0ffee12ab34', schedule: { schedule_id: scheduleId, scheduled_at: firedAt, trigger },
      })
      this.synths.set(id, synth)
    }
    return id
  }

  // ---- building the synthetic runs --------------------------------------------------------------------------------------

  private summaryOf(s: Synth): WorkflowSummary {
    const summary: WorkflowSummary & Partial<WorkflowDetail> = { ...s.detail }
    for (const key of ['input', 'output', 'failure', 'cancel_requested', 'cancel_trigger', 'compensating', 'compensation_incomplete', 'steps', 'compensations', 'queries', 'updates', 'versions', 'scopes', 'build_status'] as const) delete summary[key]
    return { ...summary, steps_done: s.detail.steps.filter((x) => x.status === 'completed' || x.status === 'cancelled').length }
  }

  private append(s: Synth, type: HistoryEvent['type'], step_id: string | null, data: Record<string, unknown> | null): void {
    const seq = (s.events[s.events.length - 1]?.seq ?? 0) + 1
    s.events.push({ seq, ts: this.now(), type, step_id, attempt: null, data })
    s.detail.seq = seq
  }

  private build(
    id: string, name: string,
    o: { status: 'running' | 'completed' | 'continued_as_new'; started: number; input: unknown; attributes: AttributeValues; run: number; root: string; from: string | null; hash: string; latest: string; schedule?: WorkflowDetail['schedule']; closed?: number; to?: string },
  ): Synth {
    const closedAt = o.status === 'running' ? null : (o.closed ?? o.started + 40 * MIN)
    const open = o.status === 'running'
    const steps = [step('fetch_invoices', 'completed'), step('apply_discount', 'completed', 'activity', ['fetch_invoices']), step('await_approval', open ? 'waiting' : 'completed', 'signal', ['apply_discount'])]
    const detail: WorkflowDetail = {
      id, name, status: o.status, started_at: o.started, closed_at: closedAt, def_hash: o.hash, seq: 0, parent_id: null, steps_total: steps.length, steps_done: 0,
      input: o.input, output: null, failure: null, cancel_requested: false, cancel_trigger: 'cancel', compensating: false, compensation_incomplete: false,
      steps, compensations: [], queries: ['status'],
      attributes: o.attributes, run: o.run, root_id: o.root, continued_from: o.from, continued_to: o.to ?? null, schedule: o.schedule ?? null, updates: [], versions: {},
    }
    const synth: Synth = { detail, events: [], updates: new Map(), pending: new Map(), latestHash: o.latest }
    const at = (n: number) => o.started + n * 20_000
    const push = (type: HistoryEvent['type'], step_id: string | null, data: Record<string, unknown> | null, n: number, attempt: number | null = null) => {
      const seq = synth.events.length + 1
      synth.events.push({ seq, ts: at(n), type, step_id, attempt, data })
      detail.seq = seq
    }
    push('workflow_started', null, { workflow_id: id, name, input: o.input, search_attributes: o.attributes, ...(o.schedule ? { schedule: o.schedule } : {}) }, 0)
    if (o.run >= 3 || o.status === 'running') push('version_marked', null, { change_id: 'tax-rules', version: 2 }, 0)
    push('step_scheduled', 'fetch_invoices', { activity: 'FetchInvoices', input: { customer: o.attributes.customer ?? null } }, 1, 1)
    push('step_started', 'fetch_invoices', null, 1, 1)
    push('step_completed', 'fetch_invoices', { output: { invoices: 12 } }, 2, 1)
    push('step_scheduled', 'apply_discount', { activity: 'ApplyDiscount', input: { rate: 0.1 } }, 3, 1)
    push('step_started', 'apply_discount', null, 3, 1)
    push('step_completed', 'apply_discount', { output: { discounted: 12 } }, 4, 1)
    push('step_scheduled', 'await_approval', { kind: 'signal', signal: 'approve' }, 5, 1)
    if (o.run >= 3 && open) detail.versions = { 'tax-rules': 2, 'add-fraud-check': 1 }
    if (o.status === 'completed') {
      push('step_completed', 'await_approval', { output: { approved: true } }, 6, 1)
      push('workflow_completed', null, { output: { invoiced: 12 } }, 7)
      detail.output = { invoiced: 12 }
    }
    detail.steps_done = o.status === 'running' ? 2 : 3
    return synth
  }

  /** A bare run whose history is scripted by the caller (the scope demos). */
  private scripted(id: string, name: string, started: number, steps: StepView[], scopes: WorkflowScope[], script: (push: (type: HistoryEvent['type'], stepId: string | null, data: Record<string, unknown> | null, minute: number, attempt?: number | null) => void) => void): Synth {
    const detail: WorkflowDetail = {
      id, name, status: 'running', started_at: started, closed_at: null, def_hash: 'c0ffee12ab34', seq: 0, parent_id: null, steps_total: steps.length, steps_done: 0,
      input: { order: 'ord_4417', total: 129.9 }, output: null, failure: null, cancel_requested: false, cancel_trigger: 'cancel', compensating: false, compensation_incomplete: false,
      steps, compensations: [], queries: ['status'], attributes: { customer: 'globex', region: 'us', priority: 2 }, run: 1, root_id: id, continued_from: null, continued_to: null,
      schedule: null, updates: [], versions: {}, scopes, build: null,
    }
    const synth: Synth = { detail, events: [], updates: new Map(), pending: new Map(), latestHash: detail.def_hash }
    const push = (type: HistoryEvent['type'], stepId: string | null, data: Record<string, unknown> | null, minute: number, attempt: number | null = null) => {
      const seq = synth.events.length + 1
      synth.events.push({ seq, ts: started + minute * MIN, type, step_id: stepId, attempt, data })
      detail.seq = seq
    }
    push('workflow_started', null, { workflow_id: id, name, input: detail.input, search_attributes: detail.attributes }, 0)
    script(push)
    detail.steps_done = steps.filter((s) => ['completed', 'skipped', 'cancelled'].includes(s.status)).length
    return synth
  }

  private buildScopedOpen(id: string, now: number): Synth {
    const started = now - 14 * MIN
    const at = (n: number) => started + n * MIN
    const scoped = (stepId: string, status: StepView['status'], scope: string, deps: string[] = []): StepView => ({ ...step(stepId, status, 'activity', deps), scope })
    const steps = [
      { ...scoped('reserve_stock', 'completed', 'checkout'), started_at: at(1), closed_at: at(2), output: { reserved: 3 } },
      { ...scoped('charge_card', 'running', 'checkout', ['reserve_stock']), started_at: at(3) },
      { ...scoped('send_receipt', 'running', 'notify'), started_at: at(4) },
      scoped('audit_log', 'pending', 'cleanup', ['charge_card']),
    ]
    const scopes: WorkflowScope[] = [
      { id: 'checkout', non_cancellable: false, timeout_ms: null, status: 'running', steps: ['reserve_stock', 'charge_card'], started_at: at(1), closed_at: null, cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null },
      { id: 'notify', non_cancellable: false, timeout_ms: 30 * MIN, status: 'running', steps: ['send_receipt'], started_at: at(4), closed_at: null, cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null },
      { id: 'cleanup', non_cancellable: true, timeout_ms: null, status: 'not_started', steps: ['audit_log'], started_at: null, closed_at: null, cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null },
    ]
    const synth = this.scripted(id, 'order-fulfilment', started, steps, scopes, (push) => {
      push('scope_started', null, { scope_id: 'checkout' }, 1)
      push('step_scheduled', 'reserve_stock', { activity: 'ReserveStock', input: { sku: 'sku-77', qty: 3 }, scope: 'checkout' }, 1, 1)
      push('step_started', 'reserve_stock', null, 1, 1)
      push('step_completed', 'reserve_stock', { output: { reserved: 3 } }, 2, 1)
      push('step_scheduled', 'charge_card', { activity: 'ChargeCard', input: { amount: 129.9 }, scope: 'checkout' }, 3, 1)
      push('step_started', 'charge_card', null, 3, 1)
      push('scope_started', null, { scope_id: 'notify' }, 4)
      push('step_scheduled', 'send_receipt', { activity: 'SendReceipt', input: { to: 'buyer@example.com' }, scope: 'notify' }, 4, 1)
      push('step_started', 'send_receipt', null, 4, 1)
    })
    synth.detail.build = { set: 's-2026-10', id: '2026-10-19.b' }
    Object.assign(synth.events[0]!.data!, { build_set: 's-2026-10', build_id: '2026-10-19.b' })
    return synth
  }

  private buildScopedDone(id: string, now: number): Synth {
    const started = now - 3 * HOUR
    const at = (n: number) => started + n * MIN
    const scoped = (stepId: string, status: StepView['status'], scope: string | null, deps: string[] = []): StepView => ({ ...step(stepId, status, 'activity', deps), scope })
    const steps = [
      { ...scoped('reserve_stock', 'completed', 'checkout'), compensated: true, started_at: at(1), closed_at: at(2), output: { reserved: 2 } },
      { ...scoped('charge_card', 'cancelled', 'checkout', ['reserve_stock']), started_at: at(3), closed_at: at(5) },
      { ...scoped('apply_coupon', 'cancelled', 'checkout', ['reserve_stock']), closed_at: at(5) },
      { ...scoped('send_receipt', 'completed', 'notify'), started_at: at(7), closed_at: at(8), output: { sent: true } },
      { ...scoped('audit_log', 'completed', 'cleanup'), started_at: at(11), closed_at: at(12), output: { logged: true } },
    ]
    const scopes: WorkflowScope[] = [
      { id: 'checkout', non_cancellable: false, timeout_ms: null, status: 'cancelled', steps: ['reserve_stock', 'charge_card', 'apply_coupon'], started_at: at(1), closed_at: at(6), cancel_reason: 'customer cancelled the order (api_key=[redacted])', cancel_trigger: 'cancel', compensation_incomplete: false, failed_compensation: null },
      { id: 'notify', non_cancellable: false, timeout_ms: 2 * MIN, status: 'cancelled', steps: ['send_receipt'], started_at: at(7), closed_at: at(10), cancel_reason: null, cancel_trigger: 'timeout', compensation_incomplete: true, failed_compensation: 'compensate:send_receipt' },
      { id: 'cleanup', non_cancellable: true, timeout_ms: null, status: 'completed', steps: ['audit_log'], started_at: at(11), closed_at: at(12), cancel_reason: null, cancel_trigger: null, compensation_incomplete: false, failed_compensation: null },
    ]
    const synth = this.scripted(id, 'order-fulfilment', started, steps, scopes, (push) => {
      push('scope_started', null, { scope_id: 'checkout' }, 1)
      push('step_scheduled', 'reserve_stock', { activity: 'ReserveStock', input: { sku: 'sku-12', qty: 2 }, scope: 'checkout' }, 1, 1)
      push('step_started', 'reserve_stock', null, 1, 1)
      push('step_completed', 'reserve_stock', { output: { reserved: 2 } }, 2, 1)
      push('step_scheduled', 'charge_card', { activity: 'ChargeCard', input: { amount: 64 }, scope: 'checkout' }, 3, 1)
      push('step_started', 'charge_card', null, 3, 1)
      push('scope_cancel_requested', null, { scope_id: 'checkout', reason: 'customer cancelled the order (api_key=[redacted])', trigger: 'cancel' }, 5)
      push('step_cancelled', 'charge_card', { scope_id: 'checkout', reason: 'scope_cancelled' }, 5, 1)
      push('step_cancelled', 'apply_coupon', { scope_id: 'checkout', reason: 'scope_cancelled' }, 5)
      push('step_scheduled', 'compensate:reserve_stock', { activity: 'ReleaseStock', kind: 'compensation' }, 5, 1)
      push('step_completed', 'compensate:reserve_stock', { output: null }, 6, 1)
      push('scope_cancelled', null, { scope_id: 'checkout', compensated: true, compensation_incomplete: false }, 6)
      push('scope_started', null, { scope_id: 'notify' }, 7)
      push('step_scheduled', 'send_receipt', { activity: 'SendReceipt', input: { to: 'buyer@example.com' }, scope: 'notify' }, 7, 1)
      push('step_started', 'send_receipt', null, 7, 1)
      push('step_completed', 'send_receipt', { output: { sent: true } }, 8, 1)
      push('scope_cancel_requested', null, { scope_id: 'notify', reason: null, trigger: 'timeout' }, 9)
      push('step_scheduled', 'compensate:send_receipt', { activity: 'RecallReceipt', kind: 'compensation' }, 9, 1)
      push('step_failed', 'compensate:send_receipt', { type: 'MailGatewayError', message: 'the mail gateway refused the recall', retryable: false }, 10, 1)
      push('compensation_failed', 'compensate:send_receipt', { error: 'the mail gateway refused the recall' }, 10)
      push('scope_cancelled', null, { scope_id: 'notify', compensated: false, compensation_incomplete: true, failed_compensation: 'compensate:send_receipt' }, 10)
      push('scope_started', null, { scope_id: 'cleanup' }, 11)
      push('step_scheduled', 'audit_log', { activity: 'AuditLog', input: { order: 'ord_4402' }, scope: 'cleanup', shielded: true }, 11, 1)
      push('step_started', 'audit_log', null, 11, 1)
      push('step_completed', 'audit_log', { output: { logged: true } }, 12, 1)
      push('scope_completed', null, { scope_id: 'cleanup' }, 12)
      push('workflow_completed', null, { output: { cancelled_scopes: ['checkout', 'notify'] } }, 13)
    })
    Object.assign(synth.detail, { status: 'completed', closed_at: at(13), output: { cancelled_scopes: ['checkout', 'notify'] }, compensation_incomplete: true })
    return synth
  }

  private seedSynthetics(now: number): void {
    // A continue-as-new chain: invoice-sync, run 1 of 3 and run 2 of 3 closed by moving on, run 3 open and rich in detail.
    const root = 'invoice-sync'
    const r1 = this.build(root, root, { status: 'continued_as_new', started: now - 6 * HOUR, closed: now - 4 * HOUR, input: { customer: 'acme', cursor: 0 }, attributes: { customer: 'acme', region: 'eu', total: 1200.5, priority: 2, urgent: false }, run: 1, root, from: null, to: `${root}--r2`, hash: 'a1b2c3d4e5f6', latest: 'c0ffee12ab34' })
    const r2 = this.build(`${root}--r2`, root, { status: 'continued_as_new', started: now - 4 * HOUR, closed: now - 2 * HOUR, input: { customer: 'acme', cursor: 500 }, attributes: { customer: 'acme', region: 'eu', total: 1840, priority: 2, urgent: false }, run: 2, root, from: root, to: `${root}--r3`, hash: 'a1b2c3d4e5f6', latest: 'c0ffee12ab34' })
    for (const [r, next] of [[r1, `${root}--r2`], [r2, `${root}--r3`]] as const) {
      r.events.push({ seq: r.events.length + 1, ts: r.detail.closed_at!, type: 'workflow_continued_as_new', step_id: null, attempt: null, data: { new_run_id: next, name: root, input: r.detail.input, signals: [], run: (r.detail.run ?? 1) + 1, root_id: root, updates: [] } })
      r.detail.seq = r.events.length
    }
    const r3 = this.build(`${root}--r3`, root, {
      status: 'running', started: now - 2 * HOUR, input: { customer: 'acme', cursor: 1000, note: 'card on file', card_number: '[encrypted]' },
      attributes: { customer: 'acme', region: 'eu', total: 2310.25, priority: 3, urgent: true, due: now + 5 * 24 * HOUR, card_ref: '[encrypted]', api_token: '[redacted]' },
      run: 3, root, from: `${root}--r2`, hash: 'a1b2c3d4e5f6', latest: 'c0ffee12ab34',
    })
    // History that happened after the start: an attribute change and three updates, one of each outcome.
    const t = now - 90 * MIN
    const later = (n: number, type: HistoryEvent['type'], data: Record<string, unknown>) => r3.events.push({ seq: r3.events.length + 1, ts: t + n * MIN, type, step_id: null, attempt: null, data })
    later(1, 'search_attributes_upserted', { set: { priority: 3, urgent: true }, remove: ['legacy_flag'] })
    later(5, 'update_accepted', { update_id: 'upd-1', name: 'set_priority', input: { priority: 3 } })
    later(5, 'update_completed', { update_id: 'upd-1', name: 'set_priority', status: 'completed', result: { priority: 3, previous: 2 } })
    later(12, 'update_rejected', { update_id: 'upd-2', name: 'set_priority', input: { priority: 9 }, reason: 'validation_failed', message: 'priority must be a whole number from 1 to 5' })
    later(20, 'update_accepted', { update_id: 'upd-3', name: 'break_it', input: { force: true } })
    later(20, 'update_completed', { update_id: 'upd-3', name: 'break_it', status: 'failed', error: { type: 'PaymentGatewayError', message: 'gateway returned 502 while applying the update', retryable: true } })
    later(30, 'build_pinned', { build_set: 's-2026-10', build_id: '2026-10-12.a', previous_set: 's-2026-09' })
    r3.detail.build = { set: 's-2026-10', id: '2026-10-12.a' }
    r3.detail.seq = r3.events.length
    for (const u of [
      { id: 'upd-1', name: 'set_priority', status: 'completed', input: { priority: 3 }, result: { priority: 3, previous: 2 }, error: null, reason: null, message: null, accepted_at: t + 5 * MIN, closed_at: t + 5 * MIN },
      { id: 'upd-2', name: 'set_priority', status: 'rejected', input: { priority: 9 }, result: null, error: null, reason: 'validation_failed', message: 'priority must be a whole number from 1 to 5', accepted_at: null, closed_at: t + 12 * MIN },
      { id: 'upd-3', name: 'break_it', status: 'failed', input: { force: true }, result: null, error: { type: 'PaymentGatewayError', message: 'gateway returned 502 while applying the update', retryable: true }, reason: null, message: null, accepted_at: t + 20 * MIN, closed_at: t + 20 * MIN },
    ] as WorkflowUpdate[]) r3.updates.set(u.id, u)
    for (const s of [r1, r2, r3]) this.synths.set(s.detail.id, s)

    // An open run whose recorded history no longer matches the deployed code: replay shows where, and migrating needs force.
    const reprice = this.build('reprice-batch-7f3a', 'reprice-batch', {
      status: 'running', started: now - 50 * MIN, input: { catalogue: 'spring', dry: false }, attributes: { customer: 'globex', region: 'us', total: 88.2, priority: 5, urgent: false }, run: 1, root: 'reprice-batch-7f3a', from: null, hash: '91ab04c77d10', latest: '5d2e8f0aa913',
    })
    reprice.diverges = reprice.events
    // Pinned to the old build's set at start; nobody runs that set any more, so its activities wait (see the builds page).
    reprice.detail.build = { set: 's-2026-09', id: '2026-09-30.a' }
    Object.assign(reprice.events[0]!.data!, { build_set: 's-2026-09', build_id: '2026-09-30.a' })
    this.synths.set(reprice.detail.id, reprice)

    // Cancellation scopes: one run still going, with a scope an operator may cancel and a shielded one, and one that finished with scopes cancelled.
    for (const s of [this.buildScopedOpen('order-fulfilment-9a2e', now), this.buildScopedDone('order-fulfilment-c4b7', now)]) this.synths.set(s.detail.id, s)

    // Runs a schedule started.
    for (let i = 0; i < 3; i++) this.addScheduledRun('nightly-reconcile', 'etl-pipeline', Math.floor((now - (i + 1) * 24 * HOUR) / HOUR) * HOUR, { customer: 'internal', region: 'eu' }, 'schedule')
  }
}
