import dagre from '@dagrejs/dagre'

export interface SvgFlowNode {
  id: string
  lines: string[]
  shape: 'rect' | 'diamond' | 'cylinder' | 'state-circle'
  x: number
  y: number
  width: number
  height: number
  subgraphId?: string
}

export interface SvgSubgraph {
  id: string
  title: string
  x: number
  y: number
  width: number
  height: number
}

export interface SvgFlowEdge {
  id: string
  from: string
  to: string
  labelLines: string[]
  dashed: boolean
  pathD: string
  labelX: number
  labelY: number
  labelWidth: number
  labelHeight: number
}

export interface FlowDiagramLayout {
  kind: 'flow'
  title: string
  width: number
  height: number
  subgraphs: SvgSubgraph[]
  nodes: SvgFlowNode[]
  edges: SvgFlowEdge[]
}

export interface SeqParticipant {
  id: string
  label: string
  isActor: boolean
  x: number
}

export interface SeqEvent {
  type: 'message' | 'self' | 'note'
  stepNumber?: number
  fromIdx: number
  toIdx: number
  lines: string[]
  dashed?: boolean
  y: number
  height: number
}

export interface SequenceDiagramLayout {
  kind: 'sequence'
  title: string
  width: number
  height: number
  participants: SeqParticipant[]
  events: SeqEvent[]
}

export type MermaidDiagramLayout = FlowDiagramLayout | SequenceDiagramLayout

function wrapLabelLines(raw: string, maxChars = 34): string[] {
  const cleaned = raw
    .replace(/<br\s*\/?>/gi, ' · ')
    .replace(/\\n/g, ' · ')
    .replace(/^["']|["']$/g, '')
    .trim()

  if (!cleaned) return ['']

  const segments = cleaned.split(/\s+·\s+/)
  const lines: string[] = []

  for (const seg of segments) {
    if (seg.length <= maxChars) {
      lines.push(seg)
      continue
    }
    const words = seg.split(/\s+/)
    let current = ''
    for (const w of words) {
      if (!current) {
        current = w
      } else if (current.length + 1 + w.length <= maxChars) {
        current += ' ' + w
      } else {
        lines.push(current)
        current = w
      }
    }
    if (current) lines.push(current)
  }

  return lines.slice(0, 4)
}

interface ParsedNodeDef {
  id: string
  label: string
  shape: 'rect' | 'diamond' | 'cylinder' | 'state-circle'
}

function parseNodeToken(token: string, stateCounter: { count: number }): ParsedNodeDef {
  const t = token.trim()

  if (t === '[*]') {
    stateCounter.count++
    return {
      id: `__state_star_${stateCounter.count}`,
      label: '●',
      shape: 'state-circle',
    }
  }

  // Cylinder: id[("Label")] or id[(Label)]
  const cylMatch = t.match(/^([A-Za-z0-9_]+)\s*\[\(\s*"?([^"\)]+)"?\s*\)\]$/)
  if (cylMatch) {
    return { id: cylMatch[1]!, label: cylMatch[2]!.trim(), shape: 'cylinder' }
  }

  // Diamond: id{"Label"} or id{Label}
  const diaMatch = t.match(/^([A-Za-z0-9_]+)\s*\{\s*"?([^"\}]+)"?\s*\}$/)
  if (diaMatch) {
    return { id: diaMatch[1]!, label: diaMatch[2]!.trim(), shape: 'diamond' }
  }

  // Rect/Stadium: id["Label"] or id[Label] or id("Label")
  const rectMatch = t.match(/^([A-Za-z0-9_]+)\s*(?:\[\s*"?([^"\]]+)"?\s*\]|\(\s*"?([^"\)]+)"?\s*\))$/)
  if (rectMatch) {
    return {
      id: rectMatch[1]!,
      label: (rectMatch[2] || rectMatch[3] || rectMatch[1]!).trim(),
      shape: 'rect',
    }
  }

  const cleanId = t.replace(/[^A-Za-z0-9_-]/g, '') || 'node'
  return { id: cleanId, label: t.replace(/^["']|["']$/g, ''), shape: 'rect' }
}

function layoutSequenceDiagram(lines: string[]): SequenceDiagramLayout {
  let autonumber = false
  const participants: SeqParticipant[] = []
  const partMap = new Map<string, number>()

  const ensureParticipant = (id: string, label?: string, isActor = false): number => {
    const existing = partMap.get(id)
    if (existing !== undefined) return existing
    const idx = participants.length
    participants.push({
      id,
      label: (label || id).replace(/^["']|["']$/g, '').trim(),
      isActor,
      x: 0,
    })
    partMap.set(id, idx)
    return idx
  }

  const rawEvents: {
    type: 'message' | 'self' | 'note'
    fromIdx: number
    toIdx: number
    lines: string[]
    dashed?: boolean
    stepNumber?: number
  }[] = []

  let stepCounter = 0

  for (const line of lines.slice(1)) {
    if (line === 'autonumber') {
      autonumber = true
      continue
    }

    const partMatch = line.match(/^(participant|actor)\s+([A-Za-z0-9_]+)(?:\s+as\s+(.+))?$/)
    if (partMatch) {
      const isActor = partMatch[1] === 'actor'
      const id = partMatch[2]!
      const label = partMatch[3] || id
      ensureParticipant(id, label, isActor)
      continue
    }

    const noteMatch = line.match(/^Note\s+over\s+([^:]+):\s*(.+)$/i)
    if (noteMatch) {
      const targets = noteMatch[1]!.split(',').map((s) => s.trim())
      const fromIdx = ensureParticipant(targets[0]!)
      const toIdx = targets.length > 1 ? ensureParticipant(targets[targets.length - 1]!) : fromIdx
      rawEvents.push({
        type: 'note',
        fromIdx: Math.min(fromIdx, toIdx),
        toIdx: Math.max(fromIdx, toIdx),
        lines: wrapLabelLines(noteMatch[2]!, 48),
      })
      continue
    }

    const msgMatch = line.match(/^([A-Za-z0-9_]+)\s*(-->>|->>|-->|->)\s*([A-Za-z0-9_]+)\s*:\s*(.+)$/)
    if (msgMatch) {
      const fromIdx = ensureParticipant(msgMatch[1]!)
      const toIdx = ensureParticipant(msgMatch[3]!)
      const dashed = msgMatch[2]!.startsWith('--')
      stepCounter++
      rawEvents.push({
        type: fromIdx === toIdx ? 'self' : 'message',
        fromIdx,
        toIdx,
        dashed,
        stepNumber: autonumber ? stepCounter : undefined,
        lines: wrapLabelLines(msgMatch[4]!, 44),
      })
    }
  }

  const colSpacing = 220
  const leftPad = 120
  participants.forEach((p, idx) => {
    p.x = leftPad + idx * colSpacing
  })

  const events: SeqEvent[] = []
  let currentY = 92

  for (const ev of rawEvents) {
    const lineCount = ev.lines.length
    const height =
      ev.type === 'self'
        ? Math.max(54, lineCount * 16 + 26)
        : ev.type === 'note'
          ? Math.max(42, lineCount * 16 + 20)
          : Math.max(46, lineCount * 16 + 24)

    events.push({
      ...ev,
      y: currentY,
      height,
    })
    currentY += height + 14
  }

  const totalWidth = Math.max(560, leftPad * 2 + Math.max(0, participants.length - 1) * colSpacing + 140)
  const totalHeight = currentY + 70

  return {
    kind: 'sequence',
    title: 'Sequence Diagram',
    width: totalWidth,
    height: totalHeight,
    participants,
    events,
  }
}

function layoutFlowOrStateDiagram(lines: string[]): FlowDiagramLayout {
  const header = lines[0] || 'flowchart TD'
  const isState = header.startsWith('stateDiagram')
  let rankdir: 'TB' | 'LR' = header.includes('LR') ? 'LR' : 'TB'

  const nodesMap = new Map<string, { id: string; lines: string[]; shape: SvgFlowNode['shape']; subgraphId?: string }>()
  const subgraphTitles = new Map<string, string>()
  const subgraphChildren = new Map<string, string[]>()
  const rawEdges: { from: string; to: string; label: string; dashed: boolean }[] = []

  let currentSubgraph: string | undefined
  const stateCounter = { count: 0 }

  const registerNode = (def: ParsedNodeDef, sg?: string): string => {
    const existing = nodesMap.get(def.id)
    if (!existing) {
      const targetSg = sg ?? currentSubgraph
      nodesMap.set(def.id, {
        id: def.id,
        lines: def.shape === 'state-circle' ? ['●'] : wrapLabelLines(def.label, 30),
        shape: def.shape,
        subgraphId: targetSg,
      })
      if (targetSg) {
        const list = subgraphChildren.get(targetSg) || []
        if (!list.includes(def.id)) list.push(def.id)
        subgraphChildren.set(targetSg, list)
      }
    } else if (def.label !== def.id && existing.lines.length === 1 && existing.lines[0] === def.id) {
      existing.lines = wrapLabelLines(def.label, 30)
      existing.shape = def.shape
    }
    return def.id
  }

  for (const line of lines.slice(1)) {
    if (line.startsWith('direction ')) {
      if (!currentSubgraph) {
        if (line.includes('LR')) rankdir = 'LR'
        else if (line.includes('TB') || line.includes('TD')) rankdir = 'TB'
      }
      continue
    }

    if (line.startsWith('subgraph ')) {
      const rest = line.slice('subgraph '.length).trim()
      const m = rest.match(/^([A-Za-z0-9_]+)\s*\[\s*"?([^"\]]+)"?\s*\]$/)
      if (m) {
        currentSubgraph = m[1]!
        subgraphTitles.set(currentSubgraph, m[2]!.trim())
      } else {
        currentSubgraph = rest.replace(/[^A-Za-z0-9_]/g, '_')
        subgraphTitles.set(currentSubgraph, rest.replace(/^["']|["']$/g, ''))
      }
      if (!subgraphChildren.has(currentSubgraph)) {
        subgraphChildren.set(currentSubgraph, [])
      }
      continue
    }

    if (line === 'end') {
      currentSubgraph = undefined
      continue
    }

    // Chained simple arrows without labels: A --> B --> C
    if (!line.includes('|') && (line.match(/-->/g)?.length ?? 0) > 1) {
      const parts = line.split(/\s*-->\s*/)
      for (let i = 0; i < parts.length - 1; i++) {
        const fromDef = parseNodeToken(parts[i]!, stateCounter)
        const toDef = parseNodeToken(parts[i + 1]!, stateCounter)
        const fromId = subgraphTitles.has(fromDef.id) ? fromDef.id : registerNode(fromDef)
        const toId = subgraphTitles.has(toDef.id) ? toDef.id : registerNode(toDef)
        rawEdges.push({ from: fromId, to: toId, label: '', dashed: false })
      }
      continue
    }

    // Labeled arrow: A -->|"label"| B or A -.->|"label"| B
    const labeledMatch = line.match(/^(.+?)\s*(-->|-\.->|==>)\s*\|([^|]+)\|\s*(.+)$/)
    if (labeledMatch) {
      const fromDef = parseNodeToken(labeledMatch[1]!, stateCounter)
      const dashed = labeledMatch[2] === '-.->'
      const label = labeledMatch[3]!.replace(/^["']|["']$/g, '').trim()
      const toDef = parseNodeToken(labeledMatch[4]!, stateCounter)
      const fromId = subgraphTitles.has(fromDef.id) ? fromDef.id : registerNode(fromDef)
      const toId = subgraphTitles.has(toDef.id) ? toDef.id : registerNode(toDef)
      rawEdges.push({ from: fromId, to: toId, label, dashed })
      continue
    }

    // State diagram arrow with colon label: A --> B: label
    const stateColonMatch = line.match(/^(.+?)\s*-->\s*([^:]+):\s*(.+)$/)
    if (stateColonMatch) {
      const fromDef = parseNodeToken(stateColonMatch[1]!, stateCounter)
      const toDef = parseNodeToken(stateColonMatch[2]!, stateCounter)
      const label = stateColonMatch[3]!.trim()
      const fromId = registerNode(fromDef)
      const toId = registerNode(toDef)
      rawEdges.push({ from: fromId, to: toId, label, dashed: false })
      continue
    }

    // Unlabeled arrow: A --> B or A -.-> B
    const simpleArrow = line.match(/^(.+?)\s*(-->|-\.->|==>)\s*(.+)$/)
    if (simpleArrow) {
      const fromDef = parseNodeToken(simpleArrow[1]!, stateCounter)
      const dashed = simpleArrow[2] === '-.->'
      const toDef = parseNodeToken(simpleArrow[3]!, stateCounter)
      const fromId = subgraphTitles.has(fromDef.id) ? fromDef.id : registerNode(fromDef)
      const toId = subgraphTitles.has(toDef.id) ? toDef.id : registerNode(toDef)
      rawEdges.push({ from: fromId, to: toId, label: '', dashed })
      continue
    }

    // Standalone node declaration inside a subgraph
    const standalone = parseNodeToken(line, stateCounter)
    if (standalone.id) {
      registerNode(standalone)
    }
  }

  // Expand edges that reference a subgraph ID
  const expandedEdges: { from: string; to: string; label: string; dashed: boolean; invisible?: boolean }[] = []
  const connectedNodes = new Set<string>()

  for (const edge of rawEdges) {
    const fromChildren = subgraphChildren.get(edge.from)
    const toChildren = subgraphChildren.get(edge.to)

    const fromId = fromChildren && fromChildren.length > 0 ? fromChildren[fromChildren.length - 1]! : edge.from
    const toId = toChildren && toChildren.length > 0 ? toChildren[0]! : edge.to

    if (!nodesMap.has(fromId)) {
      registerNode({ id: fromId, label: subgraphTitles.get(fromId) || fromId, shape: 'rect' })
    }
    if (!nodesMap.has(toId)) {
      registerNode({ id: toId, label: subgraphTitles.get(toId) || toId, shape: 'rect' })
    }

    expandedEdges.push({ from: fromId, to: toId, label: edge.label, dashed: edge.dashed })
    connectedNodes.add(fromId)
    connectedNodes.add(toId)
  }

  // For subgraphs whose member nodes have no internal edges (e.g., list of tables inside a database subgraph),
  // chain them with invisible layout edges so they stack cleanly inside their subgraph box.
  const sgKeys = Array.from(subgraphChildren.keys())
  for (let sIdx = 0; sIdx < sgKeys.length; sIdx++) {
    const sgId = sgKeys[sIdx]!
    const children = subgraphChildren.get(sgId) || []
    for (let i = 0; i < children.length - 1; i++) {
      const a = children[i]!
      const b = children[i + 1]!
      if (!connectedNodes.has(b)) {
        expandedEdges.push({ from: a, to: b, label: '', dashed: false, invisible: true })
      }
    }
  }

  const graph = new dagre.graphlib.Graph({ compound: true, multigraph: true })
  graph.setGraph({
    rankdir,
    nodesep: rankdir === 'LR' ? 36 : 42,
    ranksep: rankdir === 'LR' ? 76 : 64,
    marginx: 36,
    marginy: 36,
  })
  graph.setDefaultEdgeLabel(() => ({}))

  for (const [sgId, title] of subgraphTitles.entries()) {
    graph.setNode(sgId, { label: title, clusterLabelPos: 'top' })
  }

  for (const node of nodesMap.values()) {
    if (node.shape === 'state-circle') {
      graph.setNode(node.id, { width: 28, height: 28 })
    } else {
      const maxLineLen = Math.max(...node.lines.map((l) => l.length), 8)
      const width =
        node.shape === 'diamond'
          ? Math.max(154, maxLineLen * 7.8 + 46)
          : Math.max(144, maxLineLen * 7.4 + 34)
      const height =
        node.shape === 'diamond'
          ? Math.max(66, node.lines.length * 18 + 34)
          : Math.max(46, node.lines.length * 18 + 22)
      graph.setNode(node.id, { width, height })
    }
    if (node.subgraphId && subgraphTitles.has(node.subgraphId)) {
      graph.setParent(node.id, node.subgraphId)
    }
  }

  const visibleEdges = expandedEdges.map((edge, idx) => {
    const labelLines = edge.label ? wrapLabelLines(edge.label, 28) : []
    const labelWidth = labelLines.length
      ? Math.max(...labelLines.map((l) => l.length)) * 6.5 + 16
      : 0
    const labelHeight = labelLines.length ? labelLines.length * 15 + 10 : 0
    graph.setEdge(edge.from, edge.to, { width: labelWidth, height: labelHeight }, `e${idx}`)
    return {
      id: `e${idx}`,
      from: edge.from,
      to: edge.to,
      labelLines,
      labelWidth,
      labelHeight,
      dashed: edge.dashed,
      invisible: Boolean(edge.invisible),
    }
  })

  dagre.layout(graph)

  const layoutNodes: SvgFlowNode[] = []
  const nodePosMap = new Map<string, SvgFlowNode>()

  for (const node of nodesMap.values()) {
    const pos = graph.node(node.id)
    if (!pos) continue
    const item: SvgFlowNode = {
      id: node.id,
      lines: node.lines,
      shape: node.shape,
      x: pos.x,
      y: pos.y,
      width: pos.width,
      height: pos.height,
      subgraphId: node.subgraphId,
    }
    layoutNodes.push(item)
    nodePosMap.set(node.id, item)
  }

  const layoutSubgraphs: SvgSubgraph[] = []
  for (const [sgId, title] of subgraphTitles.entries()) {
    const childIds = subgraphChildren.get(sgId) || []
    const memberNodes = childIds.map((cid) => nodePosMap.get(cid)).filter((n): n is SvgFlowNode => Boolean(n))
    if (memberNodes.length === 0) continue
    const minX = Math.min(...memberNodes.map((n) => n.x - n.width / 2)) - 20
    const maxX = Math.max(...memberNodes.map((n) => n.x + n.width / 2)) + 20
    const minY = Math.min(...memberNodes.map((n) => n.y - n.height / 2)) - 36
    const maxY = Math.max(...memberNodes.map((n) => n.y + n.height / 2)) + 18
    const titleMinWidth = title.length * 7.2 + 32
    layoutSubgraphs.push({
      id: sgId,
      title,
      x: minX,
      y: minY,
      width: Math.max(180, titleMinWidth, maxX - minX),
      height: Math.max(80, maxY - minY),
    })
  }

  const layoutEdges: SvgFlowEdge[] = []
  for (const edge of visibleEdges) {
    if (edge.invisible) continue
    const dagreEdge = graph.edge(edge.from, edge.to, edge.id)
    const pts: { x: number; y: number }[] =
      dagreEdge?.points && dagreEdge.points.length >= 2
        ? dagreEdge.points
        : [
            { x: nodePosMap.get(edge.from)?.x ?? 0, y: nodePosMap.get(edge.from)?.y ?? 0 },
            { x: nodePosMap.get(edge.to)?.x ?? 100, y: nodePosMap.get(edge.to)?.y ?? 100 },
          ]

    let pathD = `M ${pts[0]!.x.toFixed(1)} ${pts[0]!.y.toFixed(1)}`
    for (let i = 1; i < pts.length; i++) {
      pathD += ` L ${pts[i]!.x.toFixed(1)} ${pts[i]!.y.toFixed(1)}`
    }

    const midIdx = Math.floor(pts.length / 2)
    const midPt =
      pts.length % 2 === 1
        ? pts[midIdx]!
        : {
            x: (pts[midIdx - 1]!.x + pts[midIdx]!.x) / 2,
            y: (pts[midIdx - 1]!.y + pts[midIdx]!.y) / 2,
          }

    layoutEdges.push({
      id: edge.id,
      from: edge.from,
      to: edge.to,
      labelLines: edge.labelLines,
      dashed: edge.dashed,
      pathD,
      labelX: midPt.x,
      labelY: midPt.y,
      labelWidth: edge.labelWidth,
      labelHeight: edge.labelHeight,
    })
  }

  let maxX = 400
  let maxY = 220
  for (const n of layoutNodes) {
    maxX = Math.max(maxX, n.x + n.width / 2 + 36)
    maxY = Math.max(maxY, n.y + n.height / 2 + 36)
  }
  for (const sg of layoutSubgraphs) {
    maxX = Math.max(maxX, sg.x + sg.width + 36)
    maxY = Math.max(maxY, sg.y + sg.height + 36)
  }

  return {
    kind: 'flow',
    title: isState ? 'State Machine Diagram' : 'Architecture Flowchart',
    width: Math.ceil(maxX),
    height: Math.ceil(maxY),
    subgraphs: layoutSubgraphs,
    nodes: layoutNodes,
    edges: layoutEdges,
  }
}

export function buildMermaidLayout(code: string): MermaidDiagramLayout {
  const lines = code
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('%%'))

  const first = lines[0] || 'flowchart TD'
  if (first.startsWith('sequenceDiagram')) {
    return layoutSequenceDiagram(lines)
  }
  return layoutFlowOrStateDiagram(lines)
}
