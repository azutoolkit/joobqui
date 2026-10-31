import type { Workflow, WorkflowNode } from '../types/console'
export interface WorkflowGraphNode { id: string; type: string; position: { x: number; y: number }; data: WorkflowNode }
export interface WorkflowGraphEdge { id: string; source: string; target: string; type: string; animated: boolean; style: { stroke: string; strokeWidth: number } }
export interface WorkflowGraph { nodes: WorkflowGraphNode[]; edges: WorkflowGraphEdge[]; error: string }
export function workflowGraph(workflow: Workflow | null): WorkflowGraph {
  if (!workflow) return { nodes: [], edges: [], error: '' }
  const invalid = () => ({ nodes: [], edges: [], error: 'The dependency graph is invalid or exceeds the 200-node / 1,000-edge inspection limit.' })
  if (!Array.isArray(workflow.nodes) || workflow.nodes.length > 200) return invalid()
  const ids = new Set<string>()
  for (const node of workflow.nodes) {
    if (!/^[A-Za-z0-9_.:-]{1,128}$/.test(node.id) || ids.has(node.id) || ![node.label, node.kind, node.status, node.duration].every(value => typeof value === 'string' && value.length <= 200) || !Number.isFinite(node.x) || !Number.isFinite(node.y) || Math.abs(node.x) > 100000 || Math.abs(node.y) > 100000 || !Array.isArray(node.dependsOn) || node.dependsOn.length > 20) return invalid()
    ids.add(node.id)
  }
  const indegree = new Map(workflow.nodes.map(node => [node.id, node.dependsOn.length])), outgoing = new Map<string, string[]>(), edges: WorkflowGraphEdge[] = []
  for (const node of workflow.nodes) {
    if (new Set(node.dependsOn).size !== node.dependsOn.length) return invalid()
    for (const from of node.dependsOn) {
      if (!ids.has(from) || from === node.id || edges.length >= 1000) return invalid()
      outgoing.set(from, [...(outgoing.get(from) ?? []), node.id])
      const source = workflow.nodes.find(value => value.id === from)!
      edges.push({ id: JSON.stringify([from, node.id]), source: from, target: node.id, type: 'default', animated: source.status === 'running' || node.status === 'running', style: { stroke: source.status === 'completed' ? 'var(--color-success)' : source.status === 'running' ? 'var(--color-primary)' : 'var(--color-base-300)', strokeWidth: 1.5 } })
    }
  }
  const ready = [...indegree].filter(([, count]) => count === 0).map(([id]) => id)
  let visited = 0
  while (ready.length) {
    const id = ready.shift()!; ++visited
    for (const next of outgoing.get(id) ?? []) { indegree.set(next, indegree.get(next)! - 1); if (indegree.get(next) === 0) ready.push(next) }
  }
  if (visited !== workflow.nodes.length) return invalid()
  return { nodes: workflow.nodes.map(node => ({ id: node.id, type: 'activity', position: { x: node.x, y: node.y }, data: { ...node, dependsOn: [...node.dependsOn] } })), edges, error: '' }
}
export function workflowObservationStale(publication: string, observedAt: string, now: number, failed = false): boolean {
  const at = Date.parse(observedAt)
  return failed || publication !== 'current' || !Number.isFinite(at) || now - at > 120000 || at - now > 60000
}
