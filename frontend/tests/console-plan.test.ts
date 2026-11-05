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
    expect(parsePlan('starter')).toBe('starter')
    expect(parsePlan('team')).toBe('team')
    expect(parsePlan('enterprise')).toBeNull()
    expect(parsePlan('<script>')).toBeNull()
    expect(parsePlan(null)).toBeNull()
  })

  it('is remembered across tabs until it is forgotten', () => {
    rememberPlan('team')
    expect(store.get(PLAN_KEY)).toBe('team')
    expect(readPlan()).toBe('team')
    expect(readPlan()).toBe('team')
    forgetPlan()
    expect(readPlan()).toBeNull()
  })

  it('ignores an unknown plan', () => {
    rememberPlan('enterprise')
    expect(store.has(PLAN_KEY)).toBe(false)
  })
})
