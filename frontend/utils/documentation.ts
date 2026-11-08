import {
  DOCUMENTATION_CATALOG,
  type DocQuadrant,
  type DocRole,
  type RawDocEntry,
} from './documentationCatalog'

export interface DocHeading {
  id: string
  level: 2 | 3 | 4
  text: string
}

export interface DocCardItem {
  title: string
  badge: string
  body: string
  targetDocId: string | null
  href: string | null
}

export interface MermaidSummary {
  diagramKind: string
  steps: { from: string; to: string; label?: string }[]
  nodes: string[]
}

export type DocBlock =
  | { type: 'heading'; id: string; level: 2 | 3 | 4; text: string }
  | { type: 'paragraph'; text: string }
  | { type: 'hint'; style: 'info' | 'success' | 'warning' | 'danger'; text: string }
  | { type: 'code'; language: string; title?: string; lineNumbers?: boolean; code: string }
  | { type: 'mermaid'; code: string; title?: string; summary: MermaidSummary }
  | { type: 'table'; headers: string[]; rows: string[][] }
  | { type: 'list'; ordered: boolean; items: string[] }
  | { type: 'quote'; text: string }
  | { type: 'cards'; cards: DocCardItem[] }
  | { type: 'stepper'; steps: { title: string; blocks: DocBlock[] }[] }
  | { type: 'tabs'; tabs: { title: string; blocks: DocBlock[] }[] }
  | { type: 'details'; summary: string; blocks: DocBlock[] }
  | { type: 'hr' }

export interface ParsedDoc extends RawDocEntry {
  headings: DocHeading[]
  blocks: DocBlock[]
  plainText: string
}

export interface DocSearchResult {
  doc: ParsedDoc
  score: number
  snippet: string
  matchedHeadings: DocHeading[]
}

export interface QuadrantMeta {
  id: DocQuadrant
  label: string
  shortLabel: string
  tagline: string
  badgeClass: string
}

export const QUADRANT_META: Record<DocQuadrant, QuadrantMeta> = {
  overview: {
    id: 'overview',
    label: 'Start Here',
    shortLabel: 'Overview',
    tagline: 'Product overview, architecture & role paths',
    badgeClass: 'bg-primary/15 text-primary border-primary/30',
  },
  tutorials: {
    id: 'tutorials',
    label: 'Get Started (Tutorials)',
    shortLabel: 'Get Started',
    tagline: 'Customer quickstarts — jobs, durable workflows & alerts',
    badgeClass: 'bg-emerald-500/15 text-emerald-400 border-emerald-500/30',
  },
  'how-to': {
    id: 'how-to',
    label: 'Develop & Integrate',
    shortLabel: 'How-To Guides',
    tagline: 'SDK workers, signals, builds, encryption & SSO',
    badgeClass: 'bg-amber-500/15 text-amber-400 border-amber-500/30',
  },
  explanation: {
    id: 'explanation',
    label: 'Core Concepts',
    shortLabel: 'Core Concepts',
    tagline: 'Durable execution, event history, Sagas & zero-trust grants',
    badgeClass: 'bg-purple-500/15 text-purple-400 border-purple-500/30',
  },
  reference: {
    id: 'reference',
    label: 'Product Reference',
    shortLabel: 'Reference',
    tagline: 'Crystal SDK, REST/WS API, CLI, env vars & RBAC matrix',
    badgeClass: 'bg-sky-500/15 text-sky-400 border-sky-500/30',
  },
  runbooks: {
    id: 'runbooks',
    label: 'Creator Architecture',
    shortLabel: 'Creator Docs',
    tagline: 'Internal monorepo, license portal, licensed deployments & agent',
    badgeClass: 'bg-rose-500/15 text-rose-400 border-rose-500/30',
  },
}

export const ROLE_META: Record<DocRole, { id: DocRole; label: string; description: string }> = {
  developer: {
    id: 'developer',
    label: 'Developer',
    description: 'Integrating the SDK, background jobs, durable workflows & Sagas',
  },
  operator: {
    id: 'operator',
    label: 'Operator / SRE',
    description: 'Deploying licensed servers, connecting SDK workers, rolling out worker builds & triaging DLQ',
  },
  admin: {
    id: 'admin',
    label: 'Security Admin',
    description: 'Configuring RBAC, OIDC SSO, 2FA, API tokens & audit retention',
  },
  creator: {
    id: 'creator',
    label: 'Creator / Platform',
    description: 'Architecting and operating the JoobQUI SaaS & Self-Hosted product',
  },
}

export function slugifyHeading(text: string): string {
  return text
    .toLowerCase()
    .replace(/[`*_~]/g, '')
    .replace(/[^\w\s-]/g, '')
    .trim()
    .replace(/\s+/g, '-')
}

const FILE_TO_DOC_ID = new Map<string, string>()
for (const entry of DOCUMENTATION_CATALOG) {
  FILE_TO_DOC_ID.set(entry.file.toLowerCase(), entry.id)
  if (entry.file.endsWith('/README.md')) {
    const folder = entry.file.slice(0, -'/README.md'.length).toLowerCase()
    FILE_TO_DOC_ID.set(folder, entry.id)
    FILE_TO_DOC_ID.set(`${folder}/`, entry.id)
  }
}

export function resolveRelativeDocLink(href: string, currentFile: string): string | null {
  if (!href || href.startsWith('http://') || href.startsWith('https://') || href.startsWith('#')) {
    return null
  }
  const cleanHref = href.split('#')[0]?.trim() || ''
  if (!cleanHref) return null

  // Direct id match
  const byId = DOCUMENTATION_CATALOG.find((d) => d.id === cleanHref)
  if (byId) return byId.id

  // Resolve relative to currentFile directory
  const currentDirParts = currentFile.split('/').slice(0, -1)
  const targetParts = [...currentDirParts]
  for (const seg of cleanHref.split('/')) {
    if (!seg || seg === '.') continue
    if (seg === '..') {
      targetParts.pop()
    } else {
      targetParts.push(seg)
    }
  }
  const normalized = targetParts.join('/').toLowerCase()
  return (
    FILE_TO_DOC_ID.get(normalized) ??
    FILE_TO_DOC_ID.get(`${normalized}.md`) ??
    FILE_TO_DOC_ID.get(`${normalized}/readme.md`) ??
    null
  )
}

function summarizeMermaid(code: string): MermaidSummary {
  const lines = code
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('%%'))
  const firstLine = lines[0] || 'flowchart'
  let diagramKind = 'Architecture Flowchart'
  if (firstLine.startsWith('sequenceDiagram')) diagramKind = 'Sequence Diagram'
  else if (firstLine.startsWith('stateDiagram')) diagramKind = 'State Machine Diagram'
  else if (firstLine.startsWith('erDiagram')) diagramKind = 'Entity Relationship Diagram'

  const nodeLabels = new Map<string, string>()
  const steps: { from: string; to: string; label?: string }[] = []

  const cleanNodeText = (raw: string): string => {
    const bracketMatch = raw.match(/^[A-Za-z0-9_]+\s*(?:\[\["?([^"\]]+)"?\]\]|\["?([^"\]]+)"?\]|\("?([^"\)]+)"?\)|\{+"?([^"\}]+)"?\}+)/)
    if (bracketMatch) {
      const label = bracketMatch[1] || bracketMatch[2] || bracketMatch[3] || bracketMatch[4] || raw
      return label.replace(/\\n/g, ' · ').trim()
    }
    return raw.replace(/^["']|["']$/g, '').replace(/\\n/g, ' · ').trim()
  }

  const extractNodeIdAndLabel = (token: string): string => {
    const trimmed = token.trim()
    const idMatch = trimmed.match(/^([A-Za-z0-9_]+)\s*(?:\[\["?([^"\]]+)"?\]\]|\["?([^"\]]+)"?\]|\("?([^"\)]+)"?\)|\{+"?([^"\}]+)"?\}+)/)
    if (idMatch) {
      const id = idMatch[1]!
      const label = (idMatch[2] || idMatch[3] || idMatch[4] || idMatch[5] || id).replace(/\\n/g, ' · ').trim()
      nodeLabels.set(id, label)
      return label
    }
    const simpleId = trimmed.replace(/[^A-Za-z0-9_*-]/g, '')
    return nodeLabels.get(simpleId) || cleanNodeText(trimmed)
  }

  for (const line of lines.slice(1)) {
    if (
      line.startsWith('subgraph ') ||
      line === 'end' ||
      line.startsWith('participant ') ||
      line.startsWith('actor ') ||
      line.startsWith('autonumber') ||
      line.startsWith('Note ')
    ) {
      const partMatch = line.match(/^(?:participant|actor)\s+([A-Za-z0-9_]+)\s+as\s+(.+)$/)
      if (partMatch) {
        nodeLabels.set(partMatch[1]!, partMatch[2]!.replace(/^["']|["']$/g, '').trim())
      }
      continue
    }

    // Sequence diagram arrows: A->>B: msg or A-->>B: msg
    const seqMatch = line.match(/^([A-Za-z0-9_]+)\s*-+>>?\+?-?\s*([A-Za-z0-9_]+)\s*:\s*(.+)$/)
    if (seqMatch) {
      const fromId = seqMatch[1]!
      const toId = seqMatch[2]!
      const from = nodeLabels.get(fromId) || fromId
      const to = nodeLabels.get(toId) || toId
      steps.push({ from, to, label: seqMatch[3]!.trim() })
      continue
    }

    // Flowchart / state arrows with |label|: A -->|label| B
    const flowLabeled = line.match(/^(.+?)\s*(?:-->|==>|-\.->|--)\s*\|([^|]+)\|\s*(.+)$/)
    if (flowLabeled) {
      const from = extractNodeIdAndLabel(flowLabeled[1]!)
      const to = extractNodeIdAndLabel(flowLabeled[3]!)
      steps.push({ from, to, label: flowLabeled[2]!.trim() })
      continue
    }

    // State diagram: A --> B : label
    const stateLabeled = line.match(/^(.+?)\s*-->\s*([^:]+):\s*(.+)$/)
    if (stateLabeled) {
      const from = extractNodeIdAndLabel(stateLabeled[1]!)
      const to = extractNodeIdAndLabel(stateLabeled[2]!)
      steps.push({ from, to, label: stateLabeled[3]!.trim() })
      continue
    }

    // Simple arrow: A --> B
    const flowSimple = line.match(/^(.+?)\s*(?:-->|==>|-\.->)\s*(.+)$/)
    if (flowSimple) {
      const from = extractNodeIdAndLabel(flowSimple[1]!)
      const to = extractNodeIdAndLabel(flowSimple[2]!)
      steps.push({ from, to })
    }
  }

  return {
    diagramKind,
    steps: steps.slice(0, 14),
    nodes: Array.from(nodeLabels.values()).slice(0, 12),
  }
}

export function parseCardsTable(html: string, currentFile: string): DocCardItem[] {
  const cards: DocCardItem[] = []
  const rowRegex = /<tr>([\s\S]*?)<\/tr>/g
  let match: RegExpExecArray | null
  while ((match = rowRegex.exec(html)) !== null) {
    const rowHtml = match[1]!
    if (rowHtml.includes('<th')) continue
    const cells: string[] = []
    const cellRegex = /<td>([\s\S]*?)<\/td>/g
    let cellMatch: RegExpExecArray | null
    while ((cellMatch = cellRegex.exec(rowHtml)) !== null) {
      cells.push(cellMatch[1]!.trim())
    }
    if (cells.length === 0) continue

    const stripLinksAndTags = (raw: string): string =>
      raw
        .replace(/<a\s+[^>]*>[\s\S]*?<\/a>/gi, '')
        .replace(/<\/?[^>]+>/g, '')
        .replace(/&amp;/g, '&')
        .replace(/&lt;/g, '<')
        .replace(/&gt;/g, '>')
        .replace(/&quot;/g, '"')
        .replace(/&#39;/g, "'")
        .replace(/\s+/g, ' ')
        .trim()

    const rawTitle = stripLinksAndTags(cells[0] || '')
    const cell1Raw = cells[1] || ''
    const cell2Raw = cells[2] || ''
    const cell1Text = stripLinksAndTags(cell1Raw)
    const cell2Text = stripLinksAndTags(cell2Raw)

    const linkMatch = cells.join(' ').match(/<a\s+href=["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/i)
    const href = linkMatch ? linkMatch[1]! : null
    const targetDocId = href ? resolveRelativeDocLink(href, currentFile) : null

    // Determine whether cell[1] is a short badge (with cell[2] as the description)
    // or cell[1] is the main description blurb (with cell[2] only holding the link).
    const cell1IsShortBadge =
      cells.length >= 3 &&
      cell2Text.length > 0 &&
      (cell1Raw.trim().startsWith('<code>') || cell1Text.length <= 36)

    const badge = cell1IsShortBadge ? cell1Text : ''
    const body = cell1IsShortBadge ? cell2Text : cell1Text || cell2Text

    cards.push({
      title: rawTitle,
      badge,
      body,
      targetDocId,
      href,
    })
  }
  return cards
}

export function parseMarkdownBlocks(
  markdown: string,
  currentFile: string,
  headingsOut?: DocHeading[],
): DocBlock[] {
  const blocks: DocBlock[] = []
  const lines = markdown.split('\n')
  let i = 0

  // Strip top H1 if present (rendered in article header)
  while (i < lines.length && lines[i]!.trim() === '') i++
  if (i < lines.length && /^#\s+/.test(lines[i]!.trim())) {
    i++
  }

  let pendingCodeMeta: { title?: string; lineNumbers?: boolean } | null = null

  while (i < lines.length) {
    const line = lines[i]!
    const trimmed = line.trim()

    if (!trimmed) {
      i++
      continue
    }

    // Ignore stray closing tags if encountered at top level
    if (
      trimmed === '{% endstepper %}' ||
      trimmed === '{% endstep %}' ||
      trimmed === '{% endtabs %}' ||
      trimmed === '{% endtab %}' ||
      trimmed === '{% endcode %}' ||
      trimmed === '{% endhint %}'
    ) {
      i++
      continue
    }

    // 1. GitBook {% code ... %} wrapper
    if (trimmed.startsWith('{% code')) {
      const titleMatch = trimmed.match(/title=["']([^"']+)["']/)
      const lineNumbers = /lineNumbers=["']true["']/.test(trimmed)
      pendingCodeMeta = {
        title: titleMatch ? titleMatch[1] : undefined,
        lineNumbers,
      }
      i++
      continue
    }

    // 2. GitBook {% hint ... %}
    if (trimmed.startsWith('{% hint')) {
      const styleMatch = trimmed.match(/style=["'](info|success|warning|danger)["']/)
      const style = (styleMatch ? styleMatch[1] : 'info') as 'info' | 'success' | 'warning' | 'danger'
      i++
      const hintLines: string[] = []
      while (i < lines.length && !lines[i]!.trim().startsWith('{% endhint %}')) {
        hintLines.push(lines[i]!)
        i++
      }
      if (i < lines.length) i++ // skip {% endhint %}
      blocks.push({
        type: 'hint',
        style,
        text: hintLines.join('\n').trim(),
      })
      continue
    }

    // 3. GitBook {% stepper %}
    if (trimmed.startsWith('{% stepper %}')) {
      i++
      const stepperLines: string[] = []
      let depth = 1
      while (i < lines.length && depth > 0) {
        const t = lines[i]!.trim()
        if (t.startsWith('{% stepper %}')) depth++
        else if (t.startsWith('{% endstepper %}')) {
          depth--
          if (depth === 0) {
            i++
            break
          }
        }
        stepperLines.push(lines[i]!)
        i++
      }

      // Split into {% step %} sections
      const steps: { title: string; blocks: DocBlock[] }[] = []
      let sIdx = 0
      while (sIdx < stepperLines.length) {
        const st = stepperLines[sIdx]!.trim()
        if (st.startsWith('{% step %}')) {
          sIdx++
          const stepBody: string[] = []
          while (sIdx < stepperLines.length && !stepperLines[sIdx]!.trim().startsWith('{% endstep %}')) {
            stepBody.push(stepperLines[sIdx]!)
            sIdx++
          }
          if (sIdx < stepperLines.length) sIdx++ // skip {% endstep %}
          let stepTitle = `Step ${steps.length + 1}`
          const nonEmptyIdx = stepBody.findIndex((l) => l.trim() !== '')
          if (nonEmptyIdx !== -1 && /^#{2,4}\s+/.test(stepBody[nonEmptyIdx]!.trim())) {
            stepTitle = stepBody[nonEmptyIdx]!.trim().replace(/^#{2,4}\s+/, '')
            stepBody.splice(nonEmptyIdx, 1)
          }
          steps.push({
            title: stepTitle,
            blocks: parseMarkdownBlocks(stepBody.join('\n'), currentFile, headingsOut),
          })
        } else {
          sIdx++
        }
      }
      blocks.push({ type: 'stepper', steps })
      continue
    }

    // 4. GitBook {% tabs %}
    if (trimmed.startsWith('{% tabs %}')) {
      i++
      const tabsLines: string[] = []
      let depth = 1
      while (i < lines.length && depth > 0) {
        const t = lines[i]!.trim()
        if (t.startsWith('{% tabs %}')) depth++
        else if (t.startsWith('{% endtabs %}')) {
          depth--
          if (depth === 0) {
            i++
            break
          }
        }
        tabsLines.push(lines[i]!)
        i++
      }

      const tabs: { title: string; blocks: DocBlock[] }[] = []
      let tIdx = 0
      while (tIdx < tabsLines.length) {
        const tt = tabsLines[tIdx]!.trim()
        if (tt.startsWith('{% tab')) {
          const titleMatch = tt.match(/title=["']([^"']+)["']/)
          const tabTitle = titleMatch ? titleMatch[1]! : `Tab ${tabs.length + 1}`
          tIdx++
          const tabBody: string[] = []
          // A tab may hold a tab group of its own: its {% endtab %} lines belong to the inner group.
          let nested = 0
          while (tIdx < tabsLines.length) {
            const bt = tabsLines[tIdx]!.trim()
            if (bt.startsWith('{% tabs %}')) nested++
            else if (bt.startsWith('{% endtabs %}')) nested--
            else if (nested === 0 && bt.startsWith('{% endtab %}')) break
            tabBody.push(tabsLines[tIdx]!)
            tIdx++
          }
          if (tIdx < tabsLines.length) tIdx++ // skip {% endtab %}
          tabs.push({
            title: tabTitle,
            blocks: parseMarkdownBlocks(tabBody.join('\n'), currentFile, headingsOut),
          })
        } else {
          tIdx++
        }
      }
      blocks.push({ type: 'tabs', tabs })
      continue
    }

    // 5. GitBook <table data-view="cards">
    if (trimmed.startsWith('<table')) {
      const tableLines: string[] = [line]
      i++
      while (i < lines.length && !lines[i]!.includes('</table>')) {
        tableLines.push(lines[i]!)
        i++
      }
      if (i < lines.length) {
        tableLines.push(lines[i]!)
        i++
      }
      const cards = parseCardsTable(tableLines.join('\n'), currentFile)
      if (cards.length > 0) {
        blocks.push({ type: 'cards', cards })
      }
      continue
    }

    // 6. Collapsible <details>
    if (trimmed.startsWith('<details')) {
      i++
      let summary = 'Details'
      const detailLines: string[] = []
      while (i < lines.length && !lines[i]!.trim().startsWith('</details>')) {
        const dl = lines[i]!.trim()
        const sumMatch = dl.match(/<summary>([\s\S]*?)<\/summary>/)
        if (sumMatch) {
          summary = sumMatch[1]!.replace(/<\/?[^>]+>/g, '').trim()
        } else {
          detailLines.push(lines[i]!)
        }
        i++
      }
      if (i < lines.length) i++ // skip </details>
      blocks.push({
        type: 'details',
        summary,
        blocks: parseMarkdownBlocks(detailLines.join('\n'), currentFile, headingsOut),
      })
      continue
    }

    // 7. Fenced code block ```
    if (trimmed.startsWith('```')) {
      const lang = trimmed.slice(3).trim() || 'text'
      i++
      const codeLines: string[] = []
      while (i < lines.length && !lines[i]!.trim().startsWith('```')) {
        codeLines.push(lines[i]!)
        i++
      }
      if (i < lines.length) i++ // skip closing ```
      const rawCode = codeLines.join('\n')
      if (lang === 'mermaid') {
        blocks.push({
          type: 'mermaid',
          code: rawCode,
          title: pendingCodeMeta?.title,
          summary: summarizeMermaid(rawCode),
        })
      } else {
        blocks.push({
          type: 'code',
          language: lang,
          title: pendingCodeMeta?.title,
          lineNumbers: pendingCodeMeta?.lineNumbers,
          code: rawCode,
        })
      }
      pendingCodeMeta = null
      continue
    }

    // 8. Horizontal rule
    if (/^---+$/.test(trimmed)) {
      blocks.push({ type: 'hr' })
      i++
      continue
    }

    // 9. Headings (##, ###, ####)
    const headingMatch = trimmed.match(/^(#{2,4})\s+(.+)$/)
    if (headingMatch) {
      const level = Math.min(4, Math.max(2, headingMatch[1]!.length)) as 2 | 3 | 4
      const text = headingMatch[2]!.trim()
      const id = slugifyHeading(text)
      if (headingsOut) {
        headingsOut.push({ id, level, text })
      }
      blocks.push({ type: 'heading', id, level, text })
      i++
      continue
    }

    // 10. Markdown Table
    if (trimmed.startsWith('|') && i + 1 < lines.length && /^\s*\|[\s:|-]+\|\s*$/.test(lines[i + 1]!)) {
      const parseCells = (rowStr: string): string[] =>
        rowStr
          .trim()
          .replace(/^\|/, '')
          .replace(/\|$/, '')
          .split('|')
          .map((c) => c.trim())
      const headers = parseCells(trimmed)
      i += 2 // skip header and separator row
      const rows: string[][] = []
      while (i < lines.length && lines[i]!.trim().startsWith('|')) {
        rows.push(parseCells(lines[i]!))
        i++
      }
      blocks.push({ type: 'table', headers, rows })
      continue
    }

    // 11. Blockquote
    if (trimmed.startsWith('>')) {
      const quoteLines: string[] = []
      while (i < lines.length && lines[i]!.trim().startsWith('>')) {
        quoteLines.push(lines[i]!.trim().replace(/^>\s?/, ''))
        i++
      }
      blocks.push({ type: 'quote', text: quoteLines.join('\n').trim() })
      continue
    }

    // 12. Unordered or Ordered List
    const isUl = /^[-*]\s+/.test(trimmed)
    const isOl = /^\d+\.\s+/.test(trimmed)
    if (isUl || isOl) {
      const ordered = isOl
      const items: string[] = []
      while (i < lines.length) {
        const cur = lines[i]!.trim()
        if (!cur) break
        if (ordered && /^\d+\.\s+/.test(cur)) {
          items.push(cur.replace(/^\d+\.\s+/, ''))
          i++
        } else if (!ordered && /^[-*]\s+/.test(cur)) {
          items.push(cur.replace(/^[-*]\s+/, ''))
          i++
        } else if (/^\s{2,}\S/.test(lines[i]!) && items.length > 0) {
          items[items.length - 1] += ' ' + cur
          i++
        } else {
          break
        }
      }
      blocks.push({ type: 'list', ordered, items })
      continue
    }

    // 13. Paragraph
    const paraLines: string[] = []
    while (i < lines.length) {
      const cur = lines[i]!.trim()
      if (
        !cur ||
        cur.startsWith('#') ||
        cur.startsWith('```') ||
        cur.startsWith('{%') ||
        cur.startsWith('<table') ||
        cur.startsWith('<details') ||
        cur.startsWith('|') ||
        cur.startsWith('>') ||
        /^---+$/.test(cur) ||
        /^[-*]\s+/.test(cur) ||
        /^\d+\.\s+/.test(cur)
      ) {
        break
      }
      paraLines.push(cur)
      i++
    }
    if (paraLines.length > 0) {
      blocks.push({ type: 'paragraph', text: paraLines.join(' ') })
    } else {
      i++
    }
  }

  return blocks
}

let cachedDocs: ParsedDoc[] | null = null

export function getAllDocumentation(): ParsedDoc[] {
  if (cachedDocs) return cachedDocs
  cachedDocs = DOCUMENTATION_CATALOG.map((entry) => {
    const headings: DocHeading[] = []
    const blocks = parseMarkdownBlocks(entry.markdown, entry.file, headings)
    const plainText = entry.markdown
      .replace(/```[\s\S]*?```/g, ' ')
      .replace(/\{%[\s\S]*?%\}/g, ' ')
      .replace(/<[^>]+>/g, ' ')
      .replace(/[#*_`>|~-]/g, ' ')
      .replace(/\s+/g, ' ')
      .trim()

    return {
      ...entry,
      headings,
      blocks,
      plainText,
    }
  })
  return cachedDocs
}

export function getDocById(id: string | null | undefined): ParsedDoc {
  const docs = getAllDocumentation()
  if (!id) return docs[0]!
  const normalized = id.trim().replace(/^\//, '').replace(/\.md$/, '')
  return (
    docs.find((d) => d.id === normalized) ??
    docs.find((d) => d.file.replace(/\.md$/, '') === normalized) ??
    docs[0]!
  )
}

export function getAdjacentDocs(currentId: string): { prev: ParsedDoc | null; next: ParsedDoc | null } {
  const docs = getAllDocumentation()
  const idx = docs.findIndex((d) => d.id === currentId)
  if (idx === -1) return { prev: null, next: null }
  return {
    prev: idx > 0 ? docs[idx - 1]! : null,
    next: idx < docs.length - 1 ? docs[idx + 1]! : null,
  }
}

export function searchDocumentation(
  query: string,
  options?: {
    quadrant?: DocQuadrant | 'all'
    role?: DocRole | 'all'
  },
): DocSearchResult[] {
  const docs = getAllDocumentation()
  const quadrantFilter = options?.quadrant ?? 'all'
  const roleFilter = options?.role ?? 'all'

  const filtered = docs.filter((doc) => {
    if (quadrantFilter !== 'all' && doc.quadrant !== quadrantFilter) return false
    if (roleFilter !== 'all' && !doc.roles.includes(roleFilter)) return false
    return true
  })

  const q = query.trim().toLowerCase()
  if (!q) {
    return filtered.map((doc) => ({
      doc,
      score: 1,
      snippet: doc.description,
      matchedHeadings: doc.headings.slice(0, 3),
    }))
  }

  const terms = q.split(/\s+/).filter(Boolean)
  const results: DocSearchResult[] = []

  for (const doc of filtered) {
    const titleLower = doc.title.toLowerCase()
    const descLower = doc.description.toLowerCase()
    const bodyLower = doc.plainText.toLowerCase()

    let score = 0
    for (const term of terms) {
      if (titleLower.includes(term)) score += 25
      if (descLower.includes(term)) score += 12
      if (bodyLower.includes(term)) score += 5
    }

    const matchedHeadings = doc.headings.filter((h) => {
      const hl = h.text.toLowerCase()
      return terms.some((t) => hl.includes(t))
    })
    score += matchedHeadings.length * 10

    if (score > 0) {
      let snippet = doc.description
      const firstTerm = terms[0]!
      const matchIdx = bodyLower.indexOf(firstTerm)
      if (matchIdx !== -1) {
        const start = Math.max(0, matchIdx - 60)
        const end = Math.min(doc.plainText.length, matchIdx + 140)
        snippet =
          (start > 0 ? '…' : '') +
          doc.plainText.slice(start, end).trim() +
          (end < doc.plainText.length ? '…' : '')
      }

      results.push({
        doc,
        score,
        snippet,
        matchedHeadings: matchedHeadings.slice(0, 4),
      })
    }
  }

  return results.sort((a, b) => b.score - a.score)
}
