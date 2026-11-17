import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { BILLING_KEY, PLAN_KEY, forgetPlan, parseBilling, parsePlan, planPrice, readBilling, readPlan, rememberPlan } from '../console/utils/plan'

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

  it('accepts only the self-serve plans, and reads a retired Starter or Team link as Pro', () => {
    expect(parsePlan('pro')).toBe('pro')
    expect(parsePlan('starter')).toBe('pro')
    expect(parsePlan('team')).toBe('pro')
    expect(parsePlan('enterprise')).toBeNull()
    expect(parsePlan('<script>')).toBeNull()
    expect(parsePlan(null)).toBeNull()
  })

  it('accepts only the two billing intervals', () => {
    expect(parseBilling('monthly')).toBe('monthly')
    expect(parseBilling('yearly')).toBe('yearly')
    expect(parseBilling('weekly')).toBeNull()
    expect(parseBilling(undefined)).toBeNull()
  })

  it('is remembered across tabs, with its billing interval, until it is forgotten', () => {
    rememberPlan('pro', 'yearly')
    expect(store.get(PLAN_KEY)).toBe('pro')
    expect(store.get(BILLING_KEY)).toBe('yearly')
    expect(readPlan()).toBe('pro')
    expect(readBilling()).toBe('yearly')
    forgetPlan()
    expect(readPlan()).toBeNull()
    expect(readBilling()).toBeNull()
  })

  it('remembers a plan without a billing interval, and ignores a bad interval', () => {
    rememberPlan('pro', 'weekly')
    expect(store.get(PLAN_KEY)).toBe('pro')
    expect(store.has(BILLING_KEY)).toBe(false)
    expect(readBilling()).toBeNull()
  })

  it('does not keep the billing interval of an earlier link when a new link has none', () => {
    rememberPlan('pro', 'yearly')
    rememberPlan('starter')
    expect(readPlan()).toBe('pro')
    expect(readBilling()).toBeNull()
  })

  it('ignores an unknown plan', () => {
    rememberPlan('enterprise', 'yearly')
    expect(store.has(PLAN_KEY)).toBe(false)
    expect(store.has(BILLING_KEY)).toBe(false)
  })

  it('prices what the website sells', () => {
    expect(planPrice('pro', 'monthly')).toBe('$149 / month')
    expect(planPrice('pro', 'yearly')).toBe('$1,490 / year')
    expect(planPrice('enterprise', 'yearly')).toBe('$9,000 / year')
    expect(planPrice('enterprise', 'monthly')).toBeNull()
  })
})
