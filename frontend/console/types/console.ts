export interface Organization { id: string; slug: string; name: string; role: 'viewer' | 'operator' | 'admin' }
export interface Identity { organizations: Organization[]; organization_id: string; account_id: number; role: Organization['role']; environment_id: string | null; organization_locked: boolean; mfa_enrolling?: boolean; platform_admin?: boolean }
export interface Observation { level?: 'Durable' | 'Weak' | 'None' | 'Unverified'; reasons?: string[]; observed_at?: string; connected?: boolean; used_memory_bytes?: number | null; maxmemory_bytes?: number | null; maxmemory_policy?: string | null }
export interface Environment { id: string; organization_id: string; slug: string; name: string; status: string; credential_revision: number; observation: Observation }
