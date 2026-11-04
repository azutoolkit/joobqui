import type { JoobqApi } from './contract'

let current: JoobqApi | null = null

/** Installs the backend the app talks to (the plugin does this once; tests install a mock). */
export function setApi(api: JoobqApi): void {
  current = api
}

export function hasApi(): boolean {
  return current !== null
}

export function getApi(): JoobqApi {
  if (!current) throw new Error('API not initialised: install a driver with setApi() first')
  return current
}
