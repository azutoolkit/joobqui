import type { AlertRule, AlertSeverity, ChannelInput, ChannelKind, NotificationChannel } from '~/types/alert'

const OPERATOR_SYMBOLS: Record<string, string> = {
  greater_than: '>',
  greater_than_or_equal: '>=',
  less_than: '<',
  less_than_or_equal: '<=',
  equal: '==',
  not_equal: '!=',
}

/** "error_rate_trend > 5 for 5m": what a rule checks, in one line. */
export function ruleCondition(rule: Pick<AlertRule, 'metric' | 'operator' | 'threshold' | 'duration_seconds'>): string {
  const base = `${rule.metric} ${OPERATOR_SYMBOLS[rule.operator] ?? rule.operator} ${rule.threshold}`
  return rule.duration_seconds > 0 ? `${base} for ${formatSeconds(rule.duration_seconds)}` : base
}

export function formatSeconds(seconds: number): string {
  if (seconds % 3600 === 0 && seconds >= 3600) return `${seconds / 3600}h`
  if (seconds % 60 === 0 && seconds >= 60) return `${seconds / 60}m`
  return `${seconds}s`
}

export const severityVariant = (severity: AlertSeverity): 'danger' | 'warning' | 'muted' =>
  severity === 'critical' || severity === 'error' ? 'danger' : severity === 'warning' ? 'warning' : 'muted'

/** What the channel form holds while it is open. */
export interface ChannelForm {
  name: string
  kind: ChannelKind
  min_severity: AlertSeverity
  enabled: boolean
  email: string
  url: string
  secret: string
}

export const emptyChannelForm = (): ChannelForm => ({ name: '', kind: 'slack', min_severity: 'info', enabled: true, email: '', url: '', secret: '' })

export function formFromChannel(channel: NotificationChannel): ChannelForm {
  return { name: channel.name, kind: channel.kind, min_severity: channel.min_severity, enabled: channel.enabled, email: channel.email ?? '', url: '', secret: '' }
}

/** What each kind of channel asks for, so the form shows only the fields that apply. */
export const channelFields = (kind: ChannelKind) => ({
  email: kind === 'email',
  url: kind !== 'email',
  urlRequired: kind === 'slack' || kind === 'webhook',
  secret: kind === 'pagerduty' || kind === 'webhook',
  secretLabel: kind === 'pagerduty' ? 'Integration key' : 'Signing secret (optional)',
})

/**
 * The request for a form. When editing, a URL or secret left blank is left out so the server keeps the stored one: the
 * server never sends them back, so the form cannot show them, and sending blanks would only erase them.
 */
export function channelInput(form: ChannelForm, editing: boolean): ChannelInput {
  const fields = channelFields(form.kind)
  const input: ChannelInput = { name: form.name.trim(), enabled: form.enabled, min_severity: form.min_severity }
  if (!editing) input.kind = form.kind
  if (fields.email) input.email = form.email.trim()
  if (fields.url && form.url.trim()) input.url = form.url.trim()
  if (fields.secret && form.secret) input.secret = form.secret
  return input
}

/** Why a form cannot be sent yet, or null. The server checks everything again; this saves a round trip. */
export function channelProblem(form: ChannelForm, editing: boolean): string | null {
  const fields = channelFields(form.kind)
  if (!form.name.trim()) return 'Give the channel a name'
  if (fields.email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(form.email.trim())) return 'Enter a valid email address'
  if (!editing && fields.urlRequired && !form.url.trim()) return 'Enter the webhook URL'
  if (form.url.trim() && !/^https:\/\//i.test(form.url.trim())) return 'The URL must start with https://'
  if (!editing && form.kind === 'pagerduty' && !form.secret) return 'Enter the PagerDuty integration key'
  return null
}
