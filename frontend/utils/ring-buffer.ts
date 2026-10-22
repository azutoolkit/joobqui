/** Fixed-capacity buffer that overwrites its oldest item; used for live chart series. */
export class RingBuffer<T> {
  private items: T[] = []

  constructor(readonly capacity: number) {}

  push(item: T): void {
    this.items.push(item)
    if (this.items.length > this.capacity) this.items.shift()
  }

  get size(): number {
    return this.items.length
  }

  toArray(): T[] {
    return this.items.slice()
  }

  clear(): void {
    this.items = []
  }

  replace(items: T[]): void {
    this.items = items.slice(-this.capacity)
  }
}
