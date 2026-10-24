import dagre from '@dagrejs/dagre'

export interface LayoutNode {
  id: string
  x: number
  y: number
}

export interface LayoutEdge {
  id: string
  source: string
  target: string
}

export const NODE_WIDTH = 224
export const NODE_HEIGHT = 100

/** Left-to-right layered layout. Only topology matters, so call it when the graph changes shape. */
export function layoutDag(steps: { id: string; depends_on: string[] }[]): { nodes: LayoutNode[]; edges: LayoutEdge[] } {
  const graph = new dagre.graphlib.Graph()
  graph.setGraph({ rankdir: 'LR', nodesep: 28, ranksep: 72, marginx: 16, marginy: 16 })
  graph.setDefaultEdgeLabel(() => ({}))

  const edges: LayoutEdge[] = []
  for (const step of steps) {
    graph.setNode(step.id, { width: NODE_WIDTH, height: NODE_HEIGHT })
    for (const dep of step.depends_on) {
      graph.setEdge(dep, step.id)
      edges.push({ id: `${dep}->${step.id}`, source: dep, target: step.id })
    }
  }
  dagre.layout(graph)

  const nodes = steps.map(({ id }) => {
    const n = graph.node(id)
    return { id, x: n.x - NODE_WIDTH / 2, y: n.y - NODE_HEIGHT / 2 }
  })
  return { nodes, edges }
}

/** A key that changes only when nodes or edges do, so status updates do not trigger a re-layout. */
export const topologyKey = (steps: { id: string; depends_on: string[] }[]) =>
  steps.map((s) => `${s.id}<${s.depends_on.join(',')}`).join('|')
