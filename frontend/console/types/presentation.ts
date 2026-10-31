export type Tone = 'primary' | 'success' | 'warning' | 'error' | 'neutral'
export interface CommandItem { id: string; title: string; detail: string; group: string; kind: 'navigate' | 'environment' | 'theme' | 'action' | 'job-search'; value: string }
export interface MetricModel { key: 'processed' | 'completed' | 'retries' | 'dead'; label: string; value: number | null; description: string; tone: Tone; series: number[] }
