import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { PLAN_KEY, forgetPlan, parsePlan, readPlan, rememberPlan } from '../console/utils/plan'

describe('the plan picked on the website', () => {
  let store: Map<string, string>
  beforeEach(() => {
    store = new Map()
    ;(globalThis as { localStorage?: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> }).localStorage = {
      getItem: key => store.get(key) ?? null,
      setItem: (key, value) => { store.set(key, String(value)) },
      removeItem: key => { store.delete(key) },
    }
  })
  afterEach(() => { delete (globalThis as { localStorage?: unknown }).localStorage })

  it('accepts only the self-serve plans', () => {
    expect(parsePlan('pro')).toBe('pro')
    // The retired plans are not sold: a stale link to them preselects nothing.
    expect(parsePlan('starter')).toBeNull()
    expect(parsePlan('team')).toBeNull()
    expect(parsePlan('enterprise')).toBeNull()
    expect(parsePlan('<script>')).toBeNull()
    expect(parsePlan(null)).toBeNull()
  })

  it('is remembered across tabs until it is forgotten', () => {
    rememberPlan('pro')
    expect(store.get(PLAN_KEY)).toBe('pro')
    expect(readPlan()).toBe('pro')
    expect(readPlan()).toBe('pro')
    forgetPlan()
    expect(readPlan()).toBeNull()
  })

  it('ignores an unknown plan', () => {
    rememberPlan('enterprise')
    expect(store.has(PLAN_KEY)).toBe(false)
  })
})
