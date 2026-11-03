import { describe, expect, it } from 'vitest'
import {
  getAdjacentDocs,
  getAllDocumentation,
  getDocById,
  resolveRelativeDocLink,
  searchDocumentation,
} from '../utils/documentation'

describe('documentation catalog and parser', () => {
  it('loads all 27 Diátaxis and runbook documentation guides', () => {
    const docs = getAllDocumentation()
    expect(docs.length).toBe(27)
    expect(docs[0]?.id).toBe('welcome')

    for (const doc of docs) {
      expect(doc.title.length).toBeGreaterThan(2)
      expect(doc.description.length).toBeGreaterThan(10)
      expect(doc.blocks.length).toBeGreaterThan(0)
    }
  })

  it('parses GitBook steppers, tabs, hints, cards, and mermaid blocks into interactive blocks', () => {
    const welcome = getDocById('welcome')
    expect(welcome.blocks.some((b) => b.type === 'cards')).toBe(true)
    expect(welcome.blocks.some((b) => b.type === 'tabs')).toBe(true)
    expect(welcome.blocks.some((b) => b.type === 'hint')).toBe(true)
    expect(welcome.blocks.some((b) => b.type === 'mermaid')).toBe(true)

    const tutorial1 = getDocById('tutorials/01-first-10-minutes')
    const stepper = tutorial1.blocks.find((b) => b.type === 'stepper')
    expect(stepper).toBeDefined()
    if (stepper && stepper.type === 'stepper') {
      expect(stepper.steps.length).toBeGreaterThanOrEqual(4)
    }
  })

  it('resolves relative markdown links between guides accurately', () => {
    expect(resolveRelativeDocLink('tutorials/01-first-10-minutes.md', 'README.md')).toBe(
      'tutorials/01-first-10-minutes',
    )
    expect(
      resolveRelativeDocLink('../how-to/triage-and-redrive-dead-letters.md', 'tutorials/01-first-10-minutes.md'),
    ).toBe('how-to/triage-and-redrive-dead-letters')
    expect(resolveRelativeDocLink('./02-your-first-durable-workflow.md', 'tutorials/01-first-10-minutes.md')).toBe(
      'tutorials/02-your-first-durable-workflow',
    )
  })

  it('searches across titles, headings, and body content with quadrant and role filters', () => {
    const dlqResults = searchDocumentation('dead letter')
    expect(dlqResults.length).toBeGreaterThan(0)
    expect(dlqResults[0]?.doc.id).toBe('how-to/triage-and-redrive-dead-letters')

    const tutorialOnly = searchDocumentation('', { quadrant: 'tutorials' })
    expect(tutorialOnly.every((r) => r.doc.quadrant === 'tutorials')).toBe(true)
    expect(tutorialOnly.length).toBe(4)

    const adminOnly = searchDocumentation('OIDC', { role: 'admin' })
    expect(adminOnly.length).toBeGreaterThan(0)
    expect(adminOnly.every((r) => r.doc.roles.includes('admin'))).toBe(true)
  })

  it('provides previous and next navigation across the catalog', () => {
    const first = getAdjacentDocs('welcome')
    expect(first.prev).toBeNull()
    expect(first.next?.id).toBe('tutorials/overview')

    const second = getAdjacentDocs('tutorials/overview')
    expect(second.prev?.id).toBe('welcome')
    expect(second.next?.id).toBe('tutorials/01-first-10-minutes')
  })
})
