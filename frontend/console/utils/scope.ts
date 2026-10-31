/** Every scope switch cancels work and invalidates even responses already parsed. */
export class ScopeGate {
  private version = 0
  private controller = new AbortController()
  get generation() { return this.version }
  get signal() { return this.controller.signal }
  current(version: number) { return version === this.version }
  reset() { this.controller.abort(); this.controller = new AbortController(); this.version += 1 }
}
