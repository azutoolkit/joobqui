/** Milliseconds since the epoch, refreshed every second; for relative times and running durations. */
export function useClock(everyMs = 1000) {
  const now = ref(Date.now())
  useIntervalFn(() => (now.value = Date.now()), everyMs)
  return now
}
