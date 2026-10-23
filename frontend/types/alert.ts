export type AlertSeverity = 'info' | 'warning' | 'error' | 'critical'
export const ALERT_SEVERITIES: AlertSeverity[] = ['info', 'warning', 'error', 'critical']

export type AlertStatus = 'pending' | 'firing' | 'acknowledged' | 'resolved'

export interface AlertRule {
  id: string
  name: string
  description: string
  metric: string
  operator: string
  threshold: number
  duration_seconds: number
  severity: AlertSeverity
  queue: string | null
  enabled: boolean
  created_at: number
  /** The library's own rule rather than one made here: it comes back as defined after a server restart. */
  builtin: boolean
}

export interface AlertItem {
  id: string
  rule_id: string
  rule_name: string
  status: AlertStatus
  severity: AlertSeverity
  metric: string
  current_value: number
  threshold: number
  queue: string | null
  message: string
  triggered_at: number
  resolved_at: number | null
  acknowledged_at: number | null
  acknowledged_by: string | null
}

export interface PendingAlert {
  rule_id: string
  rule_name: string
  started_at: number
  remaining_seconds: number
  last_value: number
}

export interface AlertSummary {
  total_rules: number
  enabled_rules: number
  active: number
  pending: number
  critical: number
  error: number
  warning: number
  info: number
  last_evaluation: number
}

export interface AlertOverview {
  summary: AlertSummary
  active: AlertItem[]
  pending: PendingAlert[]
  recent: AlertItem[]
}

export interface AlertOption {
  id: string
  label: string
}

export interface AlertOptions {
  metrics: AlertOption[]
  operators: AlertOption[]
  severities: AlertOption[]
}

export interface NewAlertRule {
  name: string
  metric: string
  operator: string
  threshold: number
  severity: AlertSeverity
  duration_seconds: number
  description?: string
}

export type ChannelKind = 'email' | 'slack' | 'pagerduty' | 'webhook'
export const CHANNEL_KINDS: { id: ChannelKind; label: string }[] = [
  { id: 'email', label: 'Email' },
  { id: 'slack', label: 'Slack-compatible webhook' },
  { id: 'pagerduty', label: 'PagerDuty' },
  { id: 'webhook', label: 'Signed webhook' },
]

/** What the server returns: where a channel points and whether it has a key, never the URL or the key themselves. */
export interface NotificationChannel {
  id: number
  name: string
  kind: ChannelKind
  enabled: boolean
  min_severity: AlertSeverity
  email: string | null
  url_host: string | null
  has_secret: boolean
}

/** What is sent to create or change a channel. On a change, a field left out stays as it was; `secret: null` clears it. */
export interface ChannelInput {
  name?: string
  kind?: ChannelKind
  enabled?: boolean
  min_severity?: AlertSeverity
  email?: string
  url?: string
  secret?: string | null
}

export interface ChannelTestResult {
  ok: boolean
  attempts: number
  status: number | null
  error: string | null
}
