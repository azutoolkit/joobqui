import type { AlertItem, AlertOptions, AlertOverview, AlertRule, AlertSeverity, ChannelInput, ChannelTestResult, NewAlertRule, NotificationChannel } from '~/types/alert'
import { ApiError } from '~/types/api'

const METRICS = [
  ['error_rate_trend', 'Error rate (%)'],
  ['failed_job_rate', 'Failed job rate (%)'],
  ['worker_utilization', 'Worker utilization (%)'],
  ['current_size', 'Jobs waiting'],
  ['wait_time_p99', 'Wait time p99 (s)'],
  ['execution_time_p99', 'Execution time p99 (s)'],
] as const
const OPERATORS = [
  ['greater_than', '>'],
  ['greater_than_or_equal', '>='],
  ['less_than', '<'],
  ['less_than_or_equal', '<='],
  ['equal', '=='],
  ['not_equal', '!='],
] as const

/** In-memory alert rules, alerts and notification channels for the mock backend. */
export class MockAlerts {
  private rules: AlertRule[]
  private alerts: AlertItem[]
  private channels: NotificationChannel[] = []
  private nextChannel = 1

  constructor(now: number) {
    const rule = (id: string, name: string, metric: string, operator: string, threshold: number, severity: AlertSeverity, duration_seconds: number): AlertRule => ({
      id, name, description: '', metric, operator, threshold, duration_seconds, severity, queue: null, enabled: true, created_at: now - 86_400_000, builtin: true,
    })
    this.rules = [
      rule('r-error', 'High Error Rate', 'error_rate_trend', 'greater_than', 5, 'warning', 300),
      rule('r-queue', 'High Queue Size', 'current_size', 'greater_than', 10_000, 'warning', 300),
      rule('r-util', 'Low Worker Utilization', 'worker_utilization', 'less_than', 10, 'info', 600),
    ]
    this.alerts = [
      {
        id: 'a-1', rule_id: 'r-error', rule_name: 'High Error Rate', status: 'firing', severity: 'warning', metric: 'error_rate_trend', current_value: 7.4, threshold: 5,
        queue: null, message: 'High Error Rate: error_rate_trend is 7.4 (threshold: error_rate_trend > 5.0)', triggered_at: now - 12 * 60_000, resolved_at: null, acknowledged_at: null, acknowledged_by: null,
      },
      {
        id: 'a-0', rule_id: 'r-queue', rule_name: 'High Queue Size', status: 'resolved', severity: 'warning', metric: 'current_size', current_value: 12_400, threshold: 10_000,
        queue: null, message: 'High Queue Size: current_size is 12400.0 (threshold: current_size > 10000.0)', triggered_at: now - 3 * 3_600_000, resolved_at: now - 2 * 3_600_000, acknowledged_at: null, acknowledged_by: null,
      },
    ]
  }

  overview(now: number): AlertOverview {
    const active = this.alerts.filter((a) => a.status === 'firing' || a.status === 'acknowledged')
    const count = (s: AlertSeverity) => active.filter((a) => a.severity === s).length
    return {
      summary: {
        total_rules: this.rules.length, enabled_rules: this.rules.filter((r) => r.enabled).length, active: active.length, pending: 0,
        critical: count('critical'), error: count('error'), warning: count('warning'), info: count('info'), last_evaluation: now,
      },
      active,
      pending: [],
      recent: this.alerts.filter((a) => a.status === 'resolved'),
    }
  }

  options(): AlertOptions {
    return {
      metrics: METRICS.map(([id, label]) => ({ id, label })),
      operators: OPERATORS.map(([id, label]) => ({ id, label })),
      severities: (['info', 'warning', 'error', 'critical'] as const).map((id) => ({ id, label: id })),
    }
  }

  listRules(): AlertRule[] {
    return this.rules.map((r) => ({ ...r }))
  }

  createRule(input: NewAlertRule, now: number): AlertRule {
    const rule: AlertRule = { ...input, id: `r-${now}-${this.rules.length}`, description: input.description ?? '', queue: null, enabled: true, created_at: now, builtin: false }
    this.rules.push(rule)
    return { ...rule }
  }

  setRuleEnabled(id: string, enabled: boolean): AlertRule {
    const rule = this.rules.find((r) => r.id === id) ?? this.missing('rule')
    rule.enabled = enabled
    return { ...rule }
  }

  deleteRule(id: string): void {
    if (!this.rules.some((r) => r.id === id)) this.missing('rule')
    this.rules = this.rules.filter((r) => r.id !== id)
  }

  acknowledge(id: string, by: string, now: number): AlertItem {
    const alert = this.alerts.find((a) => a.id === id && a.status !== 'resolved') ?? this.missing('active alert')
    alert.status = 'acknowledged'
    alert.acknowledged_at = now
    alert.acknowledged_by = by
    return { ...alert }
  }

  listChannels(): NotificationChannel[] {
    return this.channels.map((c) => ({ ...c }))
  }

  createChannel(input: ChannelInput & { name: string; kind: NotificationChannel['kind'] }): NotificationChannel {
    if (this.channels.some((c) => c.name.toLowerCase() === input.name.toLowerCase())) throw new ApiError('conflict', `A channel named "${input.name}" already exists`, 409)
    const channel = this.fromInput({ id: this.nextChannel++, name: input.name, kind: input.kind, enabled: true, min_severity: 'info', email: null, url_host: null, has_secret: false }, input)
    this.channels.push(channel)
    return { ...channel }
  }

  updateChannel(id: number, input: ChannelInput): NotificationChannel {
    const channel = this.channels.find((c) => c.id === id) ?? this.missing('channel')
    if (input.kind && input.kind !== channel.kind) throw new ApiError('invalid_request', "A channel's kind cannot change; make a new channel.", 422)
    Object.assign(channel, this.fromInput({ ...channel }, input))
    return { ...channel }
  }

  removeChannel(id: number): void {
    if (!this.channels.some((c) => c.id === id)) this.missing('channel')
    this.channels = this.channels.filter((c) => c.id !== id)
  }

  testChannel(id: number): ChannelTestResult {
    this.channels.find((c) => c.id === id) ?? this.missing('channel')
    return { ok: true, attempts: 1, status: 200, error: null }
  }

  /** Applies the fields of a request; a URL contributes only its host, as the real server answers. */
  private fromInput(channel: NotificationChannel, input: ChannelInput): NotificationChannel {
    if (input.name !== undefined) channel.name = input.name
    if (input.enabled !== undefined) channel.enabled = input.enabled
    if (input.min_severity !== undefined) channel.min_severity = input.min_severity
    if (input.email !== undefined) channel.email = input.email
    if (input.url !== undefined) {
      let host: string
      try {
        const url = new URL(input.url)
        if (url.protocol !== 'https:') throw new Error('scheme')
        host = url.hostname
      } catch {
        throw new ApiError('invalid_request', 'url: The URL must use https', 422)
      }
      channel.url_host = host
    }
    if (input.secret !== undefined) channel.has_secret = input.secret !== null && input.secret !== ''
    return channel
  }

  private missing(what: string): never {
    throw new ApiError('not_found', `No such ${what}`, 404)
  }
}
