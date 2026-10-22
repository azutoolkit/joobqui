export interface OptimisticAction<T> {
  /** Updates local state immediately so the UI responds before the server does. */
  apply: () => void
  /** The real request. */
  commit: () => Promise<T>
  /** Restores the state `apply` changed; called only if `commit` fails. */
  rollback: () => void
}

/** Runs `commit` after applying the change locally; undoes the change and rethrows on failure. */
export async function withOptimistic<T>({ apply, commit, rollback }: OptimisticAction<T>): Promise<T> {
  apply()
  try {
    return await commit()
  } catch (error) {
    rollback()
    throw error
  }
}
