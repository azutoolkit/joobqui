import { describe, expect, it } from 'vitest'
import { ScopeGate } from '../console/utils/scope'
import { demoEnvironments, demoFleet, demoIdentity, demoWorkflows } from '../console/utils/fixtures'
describe('console tenant scope boundaries', () => {
  it('aborts outstanding work and rejects a response that finished before an environment switch', async () => {
    const scope = new ScopeGate()
    const original = scope.generation
    const signal = scope.signal
    let value: string | null = null
    let resolve!: (value: string) => void
    const response = new Promise<string>(done => { resolve = done }).then(data => { if (scope.current(original)) value = data })
    scope.reset()
    resolve('old-tenant-data')
    await response
    expect(signal.aborted).toBe(true)
    expect(value).toBeNull()
    expect(scope.signal.aborted).toBe(false)
    expect(scope.current(original)).toBe(false)
  })
  it('keeps synthetic fixtures deterministic and scoped to the selected organization', () => {
    const first = demoEnvironments(demoIdentity.organization_id)
    const other = demoEnvironments('other')
    expect(first).toEqual(demoEnvironments(demoIdentity.organization_id))
    expect(first.every(e => e.organization_id === demoIdentity.organization_id)).toBe(true)
    expect(first.map(e => e.id).some(id => other.some(e => e.id === id))).toBe(false)
    expect(demoFleet(first).partial_failure).toBe(true)
    expect(demoWorkflows[0]!.nodes.every(node => node.dependsOn.every(id => demoWorkflows[0]!.nodes.some(n => n.id === id)))).toBe(true)
  })
})
