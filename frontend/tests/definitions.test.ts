import { describe, expect, it } from 'vitest'
import { DEFINITIONS_MAX_PAGE, DEFINITIONS_PAGE, mockDefinitionNames, pageDefinitions } from '~/utils/definitions'

const names = Array.from({ length: 1000 }, (_, i) => `wf-${String(i).padStart(4, '0')}`)

describe('pageDefinitions', () => {
  it('gives the first page, the number of matches and a cursor', () => {
    const page = pageDefinitions(names)
    expect(page.items).toHaveLength(DEFINITIONS_PAGE)
    expect(page.items[0]).toEqual({ name: 'wf-0000' })
    expect(page.total).toBe(1000)
    expect(page.next_cursor).toBe('50')
    expect(page.truncated).toBe(false)
  })

  it('walks every name once and ends without a cursor', () => {
    const seen: string[] = []
    let cursor: string | undefined
    do {
      const page = pageDefinitions(names, { limit: 200, cursor })
      seen.push(...page.items.map((i) => i.name))
      cursor = page.next_cursor ?? undefined
    } while (cursor)
    expect(seen).toEqual(names)
  })

  it('keeps the page size between 1 and the server limit', () => {
    expect(pageDefinitions(names, { limit: 100_000 }).items).toHaveLength(DEFINITIONS_MAX_PAGE)
    expect(pageDefinitions(names, { limit: 0 }).items).toHaveLength(1)
    expect(pageDefinitions(names, { limit: -5 }).items).toHaveLength(1)
  })

  it('matches part of a name in any case, ignoring surrounding spaces, and counts the matches', () => {
    const page = pageDefinitions(names, { q: '  WF-09 ', limit: 10 })
    expect(page.total).toBe(100)
    expect(page.items.map((i) => i.name)).toEqual(names.slice(900, 910))
    expect(page.next_cursor).toBe('10')
    expect(pageDefinitions(names, { q: 'wf-0042' }).items).toEqual([{ name: 'wf-0042' }])
    expect(pageDefinitions(names, { q: '   ' }).total).toBe(1000)
  })

  it('answers nothing, without a cursor, for no match or a cursor past the end', () => {
    expect(pageDefinitions(names, { q: 'nothing' })).toMatchObject({ items: [], total: 0, next_cursor: null })
    expect(pageDefinitions(names, { cursor: '5000' })).toMatchObject({ items: [], next_cursor: null })
    expect(pageDefinitions(names, { cursor: 'junk' }).items[0]).toEqual({ name: 'wf-0000' })
  })
})

describe('mockDefinitionNames', () => {
  it('is the scenarios alone by default, sorted', () => {
    expect(mockDefinitionNames(['b', 'a'], 0)).toEqual(['a', 'b'])
  })

  it('adds made-up names that stay unique and sorted, up to a bound', () => {
    const many = mockDefinitionNames(['order-fulfilment'], 1500)
    expect(many).toHaveLength(1501)
    expect(many).toEqual([...many].sort())
    expect(mockDefinitionNames([], 1_000_000)).toHaveLength(20_000)
    expect(mockDefinitionNames([], -3)).toEqual([])
  })
})
