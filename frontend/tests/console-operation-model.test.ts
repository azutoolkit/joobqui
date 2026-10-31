import { describe, expect, it } from 'vitest'
import { optimisticOperation, operationIdentity, operationIsUnconfirmed } from '../console/utils/operationState'
import { operationFixture } from '../console/utils/operationFixtures'
import { formatJsonPayload } from '../console/utils/jsonPayload'
import { workflowGraph } from '../console/utils/workflowGraph'
import { demoWorkflows } from '../console/utils/fixtures'

describe('optimistic operation boundaries', () => {
  it('keeps the prior observation immutable for a denied pause rollback', () => {
    const before = operationFixture('queues', 'one'), row = before.items[0]!
    const after = optimisticOperation(before, { kind: 'pause', row, generation: 1 })
    expect(after.items[0]!.status).toBe('paused')
    expect(before.items[0]!.status).toBe('active')
    expect(after.total).toBe(before.total)
  })
  it('removes only the observed DLQ member and never decrements an absent member twice', () => {
    const before = operationFixture('dlq', 'one'), row = { ...before.items[0]!, revision: 'a'.repeat(40), position: 0 }
    before.items = [row, { ...row, position: 1 }]; before.total = 2
    const intent = { kind: 'redrive' as const, row, generation: 1, key: 'same-key' }
    const after = optimisticOperation(before, intent)
    expect(after.items).toEqual([{ ...row, position: 1 }]); expect(after.total).toBe(1)
    expect(optimisticOperation(after, intent)).toBe(after)
    expect(before.items).toHaveLength(2)
    expect(operationIdentity(row)).not.toBe(operationIdentity(before.items[1]!))
  })
  it('treats dependency loss, network errors and in-progress claims as unknown outcomes', () => {
    for (const code of ['redis_outcome_unavailable', 'control_plane_unavailable', 'request_in_progress']) expect(operationIsUnconfirmed(new Error(code))).toBe(true)
    expect(operationIsUnconfirmed(new TypeError('Failed to fetch'))).toBe(true)
    for (const code of ['forbidden_role', 'rate_limited', 'record_changed', 'idempotency_conflict']) expect(operationIsUnconfirmed(new Error(code))).toBe(false)
  })
})

describe('JSON inspection', () => {
  it('preserves escaped payload text, exponent numbers and literal types without HTML markup', () => {
    const value = { html: '<script>alert(1)</script>', escaped: 'quote " and slash \\', number: 1e25, truth: true, absent: null }
    const formatted = formatJsonPayload(value)
    expect(formatted.copyable).toBe(true)
    expect(formatted.tokens.map(token => token.text).join('')).toBe(JSON.stringify(value, null, 2))
    expect(formatted.tokens.some(token => token.kind === 'number' && token.text === '1e+25')).toBe(true)
    expect(formatted.tokens.find(token => token.text === 'true')!.kind).toBe('literal')
  })
  it('rejects cyclic values and oversized UTF-8 content rather than copying a truncated document', () => {
    const cycle: Record<string, unknown> = {}; cycle.self = cycle
    expect(formatJsonPayload(cycle).copyable).toBe(false)
    expect(formatJsonPayload({ text: '漢'.repeat(100000) }).copyable).toBe(false)
  })
})

describe('bounded dependency graph', () => {
  it('preserves deterministic joins, Bézier edges and the fixture positions', () => {
    const graph = workflowGraph(demoWorkflows[0]!)
    expect(graph.error).toBe('')
    expect(graph.nodes).toHaveLength(7)
    expect(graph.edges.filter(edge => edge.target === 'payment').map(edge => edge.source)).toEqual(['inventory', 'risk'])
    expect(graph.edges.every(edge => edge.type === 'default')).toBe(true)
    expect(graph.edges.some(edge => edge.animated)).toBe(true)
    expect(graph).toEqual(workflowGraph(demoWorkflows[0]!))
  })
  it('rejects cycles, dangling dependencies, duplicate IDs and oversized graphs', () => {
    for (const modify of [
      (w: typeof demoWorkflows[number]) => { w.nodes[0]!.dependsOn = ['notify'] },
      (w: typeof demoWorkflows[number]) => { w.nodes[0]!.dependsOn = ['missing'] },
      (w: typeof demoWorkflows[number]) => { w.nodes[1]!.id = w.nodes[0]!.id },
      (w: typeof demoWorkflows[number]) => { w.nodes = Array.from({ length: 201 }, (_, i) => ({ ...w.nodes[0]!, id: String(i) })) },
    ]) { const workflow = structuredClone(demoWorkflows[0]!); modify(workflow); expect(workflowGraph(workflow).error).not.toBe('') }
    expect(workflowGraph(null)).toEqual({ nodes: [], edges: [], error: '' })
  })
})

import { workflowObservationStale } from '../console/utils/workflowGraph'
it('marks old, invalid, future, mismatched and failed worker observations unverified', () => {
  const now = Date.parse('2026-10-31T12:00:00Z')
  expect(workflowObservationStale('current', '2026-10-31T11:59:30Z', now)).toBe(false)
  for (const at of ['invalid', '2026-10-31T11:57:00Z', '2026-10-31T12:02:00Z']) expect(workflowObservationStale('current', at, now)).toBe(true)
  expect(workflowObservationStale('stale', '2026-10-31T12:00:00Z', now)).toBe(true)
  expect(workflowObservationStale('current', '2026-10-31T12:00:00Z', now, true)).toBe(true)
})
