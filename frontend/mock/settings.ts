import { ApiError } from '~/types/api'
import type { Licence, Reconnect, Setting, SettingGroup, SettingsChange, SettingsList, SettingTest, SettingTestKind } from '~/types/settings'

type Entry = Omit<Setting, 'editable' | 'locked' | 'set' | 'value' | 'source' | 'pending_restart' | 'updated_at' | 'updated_by'> & { readonly?: boolean }

const GROUPS: SettingGroup[] = [
  { id: 'connections', label: 'Connections', critical: true },
  { id: 'access', label: 'Access', critical: true },
  { id: 'sign_in', label: 'Sign-in & SSO', critical: true },
  { id: 'mail', label: 'Mail', critical: false },
  { id: 'security', label: 'Security', critical: true },
  { id: 'retention', label: 'Retention', critical: false },
  { id: 'workflows', label: 'Workflows', critical: false },
  { id: 'alerts', label: 'Alerts', critical: false },
  { id: 'audit', label: 'Audit streaming', critical: true },
  { id: 'runtime', label: 'Runtime', critical: false },
]

const SIEM_URL = 'JOOBQUI_SIEM_URL'
const SIEM_TOKEN = 'JOOBQUI_SIEM_TOKEN'
const LIVE = ' Applies within seconds on every web instance; --worker processes pick it up when they restart.'

function entry(name: string, group: string, label: string, type: Setting['type'], store: Setting['store'], apply: Setting['apply'], help: string,
  extra: Partial<Pick<Setting, 'default' | 'options' | 'min' | 'max'>> = {}): Entry {
  return { name, group, label, type, store, apply, help, secret: type === 'secret', default: extra.default ?? null, options: extra.options ?? [], min: extra.min ?? null, max: extra.max ?? null }
}

/** A representative part of the server's catalogue (src/services/settings/catalog.cr). */
const CATALOG: Entry[] = [
  entry('DATABASE_URL', 'connections', 'PostgreSQL URL', 'secret', 'file', 'restart', 'postgres://user:password@host:5432/database. Tested before it is saved.'),
  entry('REDIS_URL', 'connections', 'Redis URL', 'secret', 'file', 'restart', 'redis://[user:password@]host[:port][/db]; the host, port, user and password below override its parts. Tested before it is saved.'),
  entry('REDIS_HOST', 'connections', 'Redis host', 'string', 'file', 'restart', 'Host name or address of Redis.', { default: 'localhost' }),
  entry('REDIS_PORT', 'connections', 'Redis port', 'int', 'file', 'restart', 'TCP port of Redis.', { default: '6379', min: 1, max: 65535 }),
  entry('REDIS_PASS', 'connections', 'Redis password', 'secret', 'file', 'restart', 'Password of Redis (or of the ACL user).'),
  entry('REDIS_TLS', 'connections', 'Redis over TLS', 'bool', 'file', 'restart', 'Connect to Redis over TLS.', { default: 'false' }),
  entry('JOOBQUI_PUBLIC_URL', 'connections', 'Public address', 'url', 'file', 'restart', 'The https address people open the console at. The licence is issued for it: disconnect before moving it.'),
  entry('JOOBQUI_SIGNUP', 'access', 'Sign-up', 'enum', 'database', 'restart', 'Who may create an account.', { default: 'closed', options: ['closed', 'invite', 'open'] }),
  entry('JOOBQUI_SESSION_TTL_MINUTES', 'access', 'Session lifetime (minutes)', 'int', 'database', 'restart', 'How long a console session lasts.', { default: '60', min: 5, max: 1440 }),
  entry('JOOBQUI_CLIENT_IP_HEADER', 'access', 'Client address header', 'string', 'database', 'live', 'The header your reverse proxy sets to the caller\'s address.' + LIVE),
  entry('JOOBQUI_MFA_REQUIRED_ROLES', 'sign_in', 'Roles that need two-factor', 'list', 'database', 'restart', 'Accounts with these roles enrol a second factor.', { options: ['viewer', 'operator', 'admin'] }),
  entry('JOOBQUI_OIDC_ISSUER', 'sign_in', 'OpenID Connect issuer', 'url', 'database', 'restart', 'Setting it turns single sign-on on.'),
  entry('JOOBQUI_OIDC_CLIENT_SECRET', 'sign_in', 'Client secret', 'secret', 'database', 'restart', 'The client secret the provider gave this server.'),
  entry('SMTP_HOST', 'mail', 'SMTP host', 'string', 'database', 'live', 'Mail server for resets, confirmations and alert channels.' + LIVE),
  entry('SMTP_PORT', 'mail', 'SMTP port', 'int', 'database', 'live', 'Submission port.' + LIVE, { default: '587', min: 1, max: 65535 }),
  entry('SMTP_USERNAME', 'mail', 'SMTP user', 'string', 'database', 'live', 'Mail is sent only with a user name.' + LIVE),
  entry('SMTP_PASSWORD', 'mail', 'SMTP password', 'secret', 'database', 'live', 'Password of the SMTP user.' + LIVE),
  entry('JOOBQUI_SDK_TOKEN', 'security', 'SDK gateway token', 'secret', 'database', 'live', 'The bearer token SDK workers send.' + LIVE),
  entry('JOOBQUI_ALLOW_ENV_TOKEN_ADMIN', 'security', 'Environment admin tokens manage access', 'bool', 'database', 'live', 'A risk: leave it off unless you need it.' + LIVE, { default: 'false' }),
  entry('JOOBQUI_AUDIT_RETENTION_DAYS', 'retention', 'Audit events kept (days)', 'int', 'database', 'restart', 'Purged at start and then daily.', { default: '365', min: 1, max: 36500 }),
  entry('JOOBQUI_WORKFLOW_SCHEDULER', 'workflows', 'Fire workflow schedules here', 'bool', 'database', 'restart', 'The web process also fires workflow schedules.', { default: 'false' }),
  entry('JOOBQUI_ALERT_NOTIFICATIONS', 'alerts', 'Send alert notifications', 'enum', 'database', 'restart', 'off stops sending alert notifications.', { default: 'on', options: ['on', 'off'] }),
  entry(SIEM_URL, 'audit', 'SIEM address', 'url', 'database', 'live', 'The https address the audit log is streamed to, one JSON object per line. Enterprise only.' + LIVE),
  entry(SIEM_TOKEN, 'audit', 'SIEM token', 'secret', 'database', 'live', 'The bearer token sent to the SIEM address. Write-only: it is never shown again.' + LIVE),
  entry('JOOBQUI_STREAM_PING_SECONDS', 'runtime', 'Live stream check (seconds)', 'int', 'database', 'restart', 'How often the live stream checks that a connection\'s session is still valid.', { default: '25', min: 1, max: 3600 }),
  entry('JOOBQUI_BOOT_WAIT_SECONDS', 'runtime', 'Start-up wait (seconds)', 'int', 'database', 'restart', 'How long start-up waits for PostgreSQL and Redis before it gives up.', { default: '60', min: 0, max: 3600 }),
]

/** What the mock's environment sets: locked in the console. */
const ENVIRONMENT: Record<string, string> = { REDIS_HOST: 'redis' }

interface Saved { value: string; updated_at: number; updated_by: string }

/** The Settings page and the Licence card against an in-browser server. */
export class MockSettings {
  private saved = new Map<string, Saved>([
    ['DATABASE_URL', { value: 'postgres://joobqui:secret@postgres:5432/joobqui', updated_at: 0, updated_by: 'setup' }],
    ['JOOBQUI_PUBLIC_URL', { value: 'https://jobs.example.com', updated_at: 0, updated_by: 'setup' }],
    ['SMTP_HOST', { value: 'smtp.example.net', updated_at: 0, updated_by: 'admin@example.com' }],
  ])
  private started = new Map<string, string | null>()
  private connected = true
  private licenceStarted = true
  private session: (Reconnect & { at: number }) | null = null
  /** Saved values the (simulated) start left out; empty unless a test sets it. */
  notApplied: { name: string; reason: string; effect: string }[] = []
  private bootId = 'mock-boot-1'
  private boots = 1

  /** *siemAllowed*: whether the (simulated) licence is Enterprise, so audit streaming may be set. */
  constructor(private readonly now: () => number, private readonly siemAllowed: () => boolean = () => true) {
    for (const e of CATALOG) this.started.set(e.name, this.current(e))
  }

  private current(e: Entry): string | null {
    if (e.readonly || ENVIRONMENT[e.name]) return ENVIRONMENT[e.name] ?? null
    return this.saved.get(e.name)?.value ?? null
  }

  list(): SettingsList {
    const skipped = (name: string) => this.notApplied.find((n) => n.name === name)
    const items = CATALOG.map((e): Setting => {
      const locked = !e.readonly && e.name in ENVIRONMENT
      const value = this.current(e)
      const record = locked || e.store !== 'database' ? undefined : this.saved.get(e.name)
      return {
        name: e.name, group: e.group, label: e.label, type: e.type, help: e.help, store: e.store, apply: e.apply,
        editable: !e.readonly && !locked, locked, secret: e.secret, set: value !== null, value: e.secret ? null : value,
        default: e.default, source: e.readonly || locked ? (value === null ? 'default' : 'environment') : value === null ? 'default' : e.store === 'file' ? 'file' : 'database',
        options: e.options, min: e.min, max: e.max,
        pending_restart: !e.readonly && !locked && e.apply === 'restart' && !skipped(e.name) && value !== (this.started.get(e.name) ?? null),
        updated_at: record?.updated_at || null, updated_by: record?.updated_by ?? null,
        not_applied: skipped(e.name) ? `${skipped(e.name)!.reason}; ${skipped(e.name)!.effect}` : null,
      }
    })
    const pending = items.filter((i) => i.pending_restart).map((i) => ({ name: i.name, label: i.label }))
    if (this.connected !== this.licenceStarted) pending.push({ name: 'licence', label: 'Licence' })
    return { groups: GROUPS, items, pending_restart: pending, unreadable: [], boot_id: this.bootId, not_applied: this.notApplied }
  }

  update(change: SettingsChange, confirm = false): SettingsList {
    const fields: Record<string, string> = {}
    const wanted: Record<string, string | null> = {}
    for (const [name, raw] of Object.entries(change)) {
      const e = CATALOG.find((c) => c.name === name)
      if (!e) fields[name] = 'is not a setting the console can change'
      else if (e.readonly) fields[name] = 'is read-only here'
      else if (name in ENVIRONMENT) fields[name] = 'is set by the environment; change it there'
      else if (raw === null) wanted[name] = null
      else {
        const problem = check(e, raw)
        if (typeof problem === 'string' && problem.startsWith('!')) fields[name] = problem.slice(1)
        else wanted[name] = problem
      }
    }
    if ('JOOBQUI_PUBLIC_URL' in wanted && this.connected) fields.JOOBQUI_PUBLIC_URL = 'cannot change while the server is connected: disconnect it on the Licence card first'
    if ('DATABASE_URL' in wanted && !confirm) fields.DATABASE_URL = 'needs confirm: true: another database has other accounts and other saved settings (an empty one has none, so nobody could sign in)'
    if ('REDIS_URL' in wanted && wanted.REDIS_URL?.includes('unreachable')) fields.REDIS_URL = 'was not saved: Redis: timed out.'
    const siem = [SIEM_URL, SIEM_TOKEN].filter((n) => n in change)
    if (siem.length && !this.siemAllowed() && !(siem.length === 2 && siem.every((n) => change[n] === null))) {
      throw new ApiError('enterprise_required', 'Audit streaming needs an Enterprise licence.', 403)
    }
    if (Object.keys(fields).length) throw new ApiError('invalid_settings', `Settings cannot be saved: ${Object.entries(fields).map(([n, m]) => `${n} ${m}`).join('; ')}`, 422, { fields })
    for (const [name, value] of Object.entries(wanted)) {
      if (value === null) this.saved.delete(name)
      else this.saved.set(name, { value, updated_at: this.now(), updated_by: 'demo' })
    }
    return this.list()
  }

  test(kind: SettingTestKind, values: SettingsChange, to?: string): SettingTest {
    if (kind === 'smtp') {
      if (!to || !/^[^@\s]+@[^@\s]+$/.test(to)) throw new ApiError('invalid_settings', 'to must be an email address to send the test message to', 422, { fields: { to: 'must be an email address to send the test message to' } })
      return { ok: true, message: `Sent a test message to ${to}.` }
    }
    if (kind === 'postgres') {
      const url = values.DATABASE_URL ?? this.saved.get('DATABASE_URL')?.value ?? ''
      return /^postgres(ql)?:\/\//.test(url) ? { ok: true, message: 'Connected to PostgreSQL 16.4.' } : { ok: false, message: 'The PostgreSQL URL must start with postgres:// or postgresql://.' }
    }
    const url = values.REDIS_URL ?? ''
    return url.includes('unreachable') ? { ok: false, message: 'Redis: timed out.' } : { ok: true, message: 'Connected to Redis 7.4.1.' }
  }

  restart(): void {
    this.bootId = `mock-boot-${++this.boots}`
    for (const e of CATALOG) this.started.set(e.name, this.current(e))
    this.licenceStarted = this.connected
  }

  licence(): Licence {
    const s = this.reconnectState()
    if (s?.status === 'connected' && !this.connected) {
      this.connected = true
      this.restart()
    }
    return this.connected
      ? { connected: true, organization_id: 'org-acme', organization_name: 'Acme', deployment_id: '6f1c2a90-0000-4000-8000-000000000001', tier: 'pro', status: 'active', eligible: true, origin: 'https://jobs.example.com', last_check_in: this.now() - 4 * 60_000, signed_check_ins: true, restart_pending: this.connected !== this.licenceStarted, reconnect: s }
      : { connected: false, organization_id: null, organization_name: null, deployment_id: null, tier: null, status: null, eligible: null, origin: null, last_check_in: null, signed_check_ins: false, restart_pending: this.connected !== this.licenceStarted, reconnect: s }
  }

  disconnect(): Licence {
    if (!this.connected) throw new ApiError('conflict', 'This server is not connected to JoobQ.', 409)
    this.connected = false
    this.session = null
    return this.licence()
  }

  /** The mock portal approves the code three seconds after it was asked for. */
  reconnect(): Reconnect {
    this.session = { status: 'pending', user_code: 'WDJB-MJHT', verification_uri: 'https://app.joobq.io/ui/connect', verification_uri_complete: 'https://app.joobq.io/ui/connect?code=WDJB-MJHT', expires_in: 600, error: null, at: this.now() }
    return this.reconnectState()!
  }

  reconnectStatus(): Reconnect {
    const s = this.reconnectState()
    if (!s) throw new ApiError('not_found', 'No reconnect was started on this instance.', 404)
    if (s.status === 'connected') {
      this.connected = true
      this.restart() // the server restarts by itself with the new licence
    }
    return s
  }

  private reconnectState(): Reconnect | null {
    if (!this.session) return null
    const elapsed = this.now() - this.session.at
    const { at: _at, ...rest } = this.session
    return { ...rest, status: elapsed >= 3000 ? 'connected' : 'pending', expires_in: Math.max(0, 600 - Math.floor(elapsed / 1000)) }
  }
}

/** The value as the server would store it, or `!message` when it does not take it. */
function check(e: Entry, raw: string): string {
  const text = raw.trim()
  if (!text) return '!must not be empty (clear it to use the default)'
  switch (e.type) {
    case 'bool':
      if (/^(true|1|yes|on)$/i.test(text)) return 'true'
      if (/^(false|0|no|off)$/i.test(text)) return 'false'
      return '!must be true or false'
    case 'int': {
      if (!/^-?\d+$/.test(text)) return '!must be a whole number'
      const n = Number(text)
      if ((e.min !== null && n < e.min) || (e.max !== null && n > e.max)) return `!must be from ${e.min} to ${e.max}`
      return String(n)
    }
    case 'enum':
      return e.options.includes(text.toLowerCase()) ? text.toLowerCase() : `!must be one of ${e.options.join(', ')}`
    case 'list': {
      const items = text.split(',').map((i) => i.trim()).filter(Boolean)
      if (e.options.length && !items.every((i) => e.options.includes(i.toLowerCase()))) return `!items must be among ${e.options.join(', ')}`
      return [...new Set(e.options.length ? items.map((i) => i.toLowerCase()) : items)].join(',')
    }
    case 'url':
      return /^https:\/\/[^/\s]+/.test(text) ? text.replace(/\/$/, '') : '!must be a https:// address'
    default:
      return text
  }
}
