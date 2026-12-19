import { describe, expect, it } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { MockSettings } from '~/mock/settings'
import { ALL_FEATURES_ON, featureOn, type Capabilities } from '~/types/api'
import type { Setting } from '~/types/settings'
import { changeFor, groupSettings, shownValue } from '~/utils/settings'

const URL_NAME = 'JOOBQUI_SIEM_URL'
const TOKEN_NAME = 'JOOBQUI_SIEM_TOKEN'
const SIEM = { [URL_NAME]: 'https://siem.example.test/ingest', [TOKEN_NAME]: 'tok-123456' }

const setting = (over: Partial<Setting>): Setting => ({
  name: 'X', group: 'audit', label: 'X', type: 'string', help: '', store: 'database', apply: 'live', editable: true, locked: false,
  secret: false, set: false, value: null, default: null, source: 'default', options: [], min: null, max: null, pending_restart: false,
  updated_at: null, updated_by: null, ...over,
})
const tokenItem = (set: boolean) => setting({ name: TOKEN_NAME, type: 'secret', secret: true, set })


describe('audit streaming capability', () => {
  it('is reported on', async () => {
    expect(ALL_FEATURES_ON.siem_streaming).toBe(true)
    expect((await createMockDriver({ latencyMs: [0, 0], failureRate: 0 }).capabilities()).features.siem_streaming).toBe(true)
  })
})

describe('mock catalogue of audit streaming', () => {
  it('has the Audit streaming group between Alerts and Runtime, with a destination and a token that is never shown', () => {
    const settings = new MockSettings(() => 0)
    const list = settings.list()
    expect(list.groups.map((g) => g.id).slice(list.groups.findIndex((g) => g.id === 'alerts'), list.groups.findIndex((g) => g.id === 'runtime') + 1)).toEqual(['alerts', 'audit', 'runtime'])
    expect(list.groups.find((g) => g.id === 'audit')).toEqual({ id: 'audit', label: 'Audit streaming', critical: true })
    const items = list.items.filter((i) => i.group === 'audit')
    expect(items.map((i) => i.name)).toEqual([URL_NAME, TOKEN_NAME])
    expect(items.find((i) => i.name === URL_NAME)).toMatchObject({ type: 'url' })
    expect(items.find((i) => i.name === TOKEN_NAME)).toMatchObject({ type: 'secret', secret: true, set: false, value: null })
    settings.update(SIEM)
    const saved = settings.list().items
    expect(saved.find((i) => i.name === TOKEN_NAME)).toMatchObject({ set: true, value: null })
    expect(saved.find((i) => i.name === URL_NAME)).toMatchObject({ set: true, value: SIEM[URL_NAME] })
  })
})

describe('audit streaming needs no licence', () => {
  const driver = (without: string[] = []) => createMockDriver({ latencyMs: [0, 0], failureRate: 0, without }).settings

  it('saves a destination and token, and lists the destination but never the token', async () => {
    const list = await driver().update(SIEM)
    expect(list.items.find((i) => i.name === URL_NAME)).toMatchObject({ set: true, value: SIEM[URL_NAME] })
    expect(list.items.find((i) => i.name === TOKEN_NAME)).toMatchObject({ set: true, value: null })
  })

  it('saves them whatever the capability flag says: nothing gates the group', async () => {
    const api = driver(['siem_streaming'])
    const list = await api.update(SIEM)
    expect(list.items.filter((i) => i.group === 'audit').map((i) => i.set)).toEqual([true, true])
  })

  it('lets one name be cleared and the other kept', () => {
    const settings = new MockSettings(() => 0)
    settings.update(SIEM)
    const list = settings.update({ [TOKEN_NAME]: null })
    expect(list.items.filter((i) => i.group === 'audit').map((i) => i.set)).toEqual([true, false])
  })

  it('offers both fields for editing, like any other group', () => {
    const audit = groupSettings(new MockSettings(() => 0).list()).find((g) => g.id === 'audit')!
    expect(audit.items.map((i) => [i.name, i.editable, i.locked])).toEqual([[URL_NAME, true, false], [TOKEN_NAME, true, false]])
    expect(audit.items.map((i) => i.help).join(' ')).not.toMatch(/enterprise|licen[cs]e/i)
    expect(changeFor(audit.items, SIEM)).toEqual(SIEM)
  })
})

describe('a server that does not report the capability', () => {
  it('reads as off, like the other newer features (such a server has no Audit streaming group)', () => {
    const caps = { api_version: 1, versions: {}, features: { ...ALL_FEATURES_ON, siem_streaming: undefined }, limits: { max_page: 1, max_payload_bytes: 1 } } as Capabilities
    expect(featureOn(caps, 'siem_streaming')).toBe(false)
    expect(featureOn(null, 'siem_streaming')).toBe(true)
  })
})

describe('the token in the console', () => {
  it('shows what was typed, else nothing, never the saved secret', () => {
    expect(shownValue(tokenItem(true), { [TOKEN_NAME]: 'typed' })).toBe('typed')
    expect(shownValue(tokenItem(true), {})).toBe('')
  })
})
