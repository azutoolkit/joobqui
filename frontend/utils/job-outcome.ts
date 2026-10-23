import type { JobOutcome } from '~/types/job'

export const noOutcome = (): JobOutcome => ({ succeeded: 0, missing: [], unsupported: [], conflicted: [], unsearched: [] })

/** Adds `more` into `into`. */
export function mergeOutcomes(into: JobOutcome, more: JobOutcome): JobOutcome {
  into.succeeded += more.succeeded
  into.missing.push(...more.missing)
  into.unsupported.push(...more.unsupported)
  into.conflicted.push(...more.conflicted)
  into.unsearched.push(...(more.unsearched ?? []))
  return into
}

/** Of the jids a call was given, the ones to take off the list: done, or already gone. Refused, changed and unsearched ones stay. */
export function handled(outcome: JobOutcome, jids: string[]): string[] {
  const kept = new Set([...outcome.unsupported, ...outcome.conflicted, ...(outcome.unsearched ?? [])])
  return jids.filter((jid) => !kept.has(jid))
}

/** One line for a toast: what was done, and why the rest was not. */
export function describeOutcome(verb: string, o: JobOutcome): { text: string; skipped: number; detail: string } {
  const unsearched = o.unsearched?.length ?? 0
  const skipped = o.missing.length + o.unsupported.length + o.conflicted.length + unsearched
  return {
    text: `${o.succeeded} ${verb}`,
    skipped,
    detail: `${o.missing.length} already gone, ${o.unsupported.length} cannot be done from their state, ${o.conflicted.length} changed meanwhile${unsearched ? `, ${unsearched} not found within the search limit (they may still exist)` : ''}`,
  }
}
