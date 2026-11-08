import { describe, expect, it } from 'vitest'
import { ScopeGate } from '../console/utils/scope'
import { demoIdentity } from '../console/utils/fixtures'
import { managementFixture } from '../console/utils/managementFixtures'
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
    expect(managementFixture('settings', demoIdentity.organization_id)).toEqual(managementFixture('settings', demoIdentity.organization_id))
    expect(managementFixture('settings', 'demo-labs').organization).toMatchObject({ id: 'demo-labs', name: 'Acme Labs' })
    expect(managementFixture('settings')).not.toHaveProperty('environments')
  })
})
