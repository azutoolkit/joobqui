/**
 * Collects items and hands them over together, at most once per `ms`. A burst of
 * realtime events then costs one render pass instead of hundreds.
 */
export class EventBuffer<T> {
  private items: T[] = []
  private timer: ReturnType<typeof setTimeout> | null = null

  constructor(private readonly flush: (items: T[]) => void, private readonly ms = 100) {}

  push(item: T): void {
    this.items.push(item)
    this.timer ??= setTimeout(() => this.drain(), this.ms)
  }

  /** Delivers what is buffered right away. */
  drain(): void {
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    if (this.items.length === 0) return
    const batch = this.items
    this.items = []
    this.flush(batch)
  }

  dispose(): void {
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    this.items = []
  }
}
