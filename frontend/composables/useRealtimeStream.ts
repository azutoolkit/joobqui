/** Connection state for the header pill. */
export function useRealtimeStream() {
  const ui = useUiStore()
  // The feed starts around hydration; until the page is mounted show what the server rendered.
  const mounted = useMounted()
  const status = computed(() => (mounted.value ? ui.connection : 'closed'))
  const label = computed(() => ({ open: 'Live', connecting: 'Connecting', reconnecting: 'Reconnecting', closed: 'Offline' })[status.value])
  return { status, label, lastEventAt: computed(() => ui.lastEventAt) }
}
