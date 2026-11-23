export type ManagementResource = 'access' | 'audit' | 'security' | 'settings'
export interface ManagementRow { id: string; email?: string; name?: string; role?: string; role_locked?: boolean; active?: boolean; actor?: string; action?: string; outcome?: string; created_at?: string; environment_id?: string | null; expires_at?: string; revoked?: boolean; account_id?: string }
export interface TenantConfiguration { id: string; slug: string; name: string; revision: number }
export interface ManagementData { items?: ManagementRow[]; next_offset?: number | null; observed_at: string; organization?: TenantConfiguration; policy?: { shared_login: boolean; token_lifetime_days: number; browser_session_minutes: number; role: string; local_self_hosted_login: boolean } }
export interface Invitation { id: string; email: string; role: string; created_at: string; expires_at: string }
export interface ManagementAction { action: 'save' | 'remove' | 'create' | 'revoke'; id?: string; body?: Record<string, unknown> }
export const managementLabels: Record<ManagementResource, string> = { access: 'Members', audit: 'Audit', security: 'Security', settings: 'Settings' }
