export type Tone = 'primary' | 'success' | 'warning' | 'error' | 'neutral'
export interface CommandItem { id: string; title: string; detail: string; group: string; kind: 'navigate' | 'theme' | 'action' | 'external'; value: string }
