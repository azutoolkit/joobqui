/**
 * Live state of the open workflow's feed. The app has one shared WebSocket (see
 * services/realtime.ts); events for the open workflow reach the workflow store, which
 * folds them into the graph and timeline without a refetch.
 */
export function useWorkflowStream() {
  const { status, label, lastEventAt } = useRealtimeStream()
  const store = useWorkflowStore()
  /** True while an open workflow follows new events; false when closed, scrubbed into the past, or offline. */
  const following = computed(() => store.isOpen && store.live && status.value === 'open')
  return { status, label, lastEventAt, following }
}
