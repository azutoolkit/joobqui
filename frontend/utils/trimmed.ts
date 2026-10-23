import type { HistoryEvent } from '~/types/workflow'

/**
 * The server announces an oversized event without its big payload values (`data.truncated` lists which, and
 * each is replaced by `{"$truncated": <bytes>}`). The history API still serves it whole.
 */
export const isTrimmed = (event: HistoryEvent): boolean => Array.isArray(event.data?.truncated) && event.data.truncated.length > 0
