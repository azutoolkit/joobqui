import { describe, expect, it } from 'vitest'
import {
  getAdjacentDocs,
  getAllDocumentation,
  getDocById,
  resolveRelativeDocLink,
  searchDocumentation,
  type DocBlock,
} from '../utils/documentation'
import { buildMermaidLayout } from '../utils/mermaidSvg'

function collectMermaidBlocks(blocks: DocBlock[]): { code: string }[] {
  const out: { code: string }[] = []
  for (const b of blocks) {
    if (b.type === 'mermaid') {
      out.push({ code: b.code })
    } else if (b.type === 'stepper') {
      for (const s of b.steps) out.push(...collectMermaidBlocks(s.blocks))
    } else if (b.type === 'tabs') {
      for (const t of b.tabs) out.push(...collectMermaidBlocks(t.blocks))
    } else if (b.type === 'details') {
      out.push(...collectMermaidBlocks(b.blocks))
    }
  }
  return out
}

describe('documentation catalog and parser', () => {
  it('loads all 29 Diátaxis and runbook documentation guides', () => {
    const docs = getAllDocumentation()
    expect(docs.length).toBe(29)
    expect(docs[0]?.id).toBe('welcome')

    for (const doc of docs) {
      expect(doc.navLabel.length).toBeGreaterThan(2)
      expect(doc.navLabel.length).toBeLessThanOrEqual(24)
      expect(doc.title.length).toBeGreaterThan(2)
      expect(doc.description.length).toBeGreaterThan(10)
      expect(doc.blocks.length).toBeGreaterThan(0)
    }
  })

  it('parses GitBook steppers, tabs, hints, cards, and mermaid blocks into interactive blocks', () => {
    const welcome = getDocById('welcome')
    expect(welcome.blocks.some((b) => b.type === 'cards')).toBe(true)
    expect(welcome.blocks.some((b) => b.type === 'hint')).toBe(true)
    expect(welcome.blocks.some((b) => b.type === 'mermaid')).toBe(true)
    expect(welcome.blocks.some((b) => b.type === 'table')).toBe(true)

    const tutorial1 = getDocById('tutorials/01-first-10-minutes')
    expect(tutorial1.blocks.some((b) => b.type === 'tabs' || (b.type === 'stepper' && b.steps.some((s) => s.blocks.some((sb) => sb.type === 'tabs'))))).toBe(true)
    const stepper = tutorial1.blocks.find((b) => b.type === 'stepper')
    expect(stepper).toBeDefined()
    if (stepper && stepper.type === 'stepper') {
      expect(stepper.steps.length).toBeGreaterThanOrEqual(4)
    }

    // Verify all <table data-view="cards"> blocks parse blurbs into card.body (never overflowing card.badge)
    for (const docId of ['welcome', 'tutorials/overview', 'how-to/overview', 'reference/overview', 'explanation/overview']) {
      const doc = getDocById(docId)
      const cardsBlock = doc.blocks.find((b) => b.type === 'cards')
      expect(cardsBlock, `cards block in ${docId}`).toBeDefined()
      if (cardsBlock && cardsBlock.type === 'cards') {
        expect(cardsBlock.cards.length).toBeGreaterThanOrEqual(3)
        for (const card of cardsBlock.cards) {
          expect(card.title.length).toBeGreaterThan(3)
          expect(card.title).not.toContain('&amp;')
          expect(card.body.length, `card body for ${card.title} in ${docId}`).toBeGreaterThan(20)
          expect(card.badge.length, `card badge for ${card.title} in ${docId}`).toBeLessThanOrEqual(36)
        }
      }
    }
  })

  it('lays out all 23 Mermaid diagrams into valid SVG flow, state, and sequence coordinates', () => {
    const docs = getAllDocumentation()
    const mermaidBlocks = docs.flatMap((d) =>
      collectMermaidBlocks(d.blocks).map((m) => ({ docId: d.id, code: m.code })),
    )
    expect(mermaidBlocks.length).toBe(23)

    for (const item of mermaidBlocks) {
      const layout = buildMermaidLayout(item.code)
      expect(layout.width, `width for ${item.docId}`).toBeGreaterThan(200)
      expect(layout.height, `height for ${item.docId}`).toBeGreaterThan(100)

      if (layout.kind === 'flow') {
        expect(layout.nodes.length, `nodes for ${item.docId}`).toBeGreaterThanOrEqual(2)
        expect(layout.edges.length, `edges for ${item.docId}`).toBeGreaterThanOrEqual(1)
        for (const node of layout.nodes) {
          expect(Number.isFinite(node.x)).toBe(true)
          expect(Number.isFinite(node.y)).toBe(true)
          expect(node.lines.join(' ')).not.toContain('<br')
        }
        for (const edge of layout.edges) {
          expect(edge.pathD).toMatch(/^M\s+[\d.-]+\s+[\d.-]+/)
          expect(edge.pathD).not.toContain('NaN')
          expect(edge.labelLines.join(' ')).not.toContain('<br')
        }
        for (const sg of layout.subgraphs) {
          expect(sg.width).toBeGreaterThan(100)
          expect(sg.height).toBeGreaterThan(50)
          expect(sg.title).not.toContain('<br')
        }
      } else {
        expect(layout.participants.length, `participants for ${item.docId}`).toBeGreaterThanOrEqual(2)
        expect(layout.events.length, `events for ${item.docId}`).toBeGreaterThanOrEqual(3)
        for (const ev of layout.events) {
          expect(Number.isFinite(ev.y)).toBe(true)
          expect(ev.lines.join(' ')).not.toContain('<br')
        }
      }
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

    const creatorOnly = searchDocumentation('', { role: 'creator' })
    expect(creatorOnly.length).toBeGreaterThanOrEqual(5)
    expect(creatorOnly.every((r) => r.doc.roles.includes('creator'))).toBe(true)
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
