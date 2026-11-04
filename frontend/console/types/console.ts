export interface Organization { id: string; slug: string; name: string; role: 'viewer' | 'operator' | 'admin' }
export interface Identity { organizations: Organization[]; organization_id: string; account_id: number; role: Organization['role']; environment_id: string | null; organization_locked: boolean; mfa_enrolling?: boolean; platform_admin?: boolean }
export interface Observation { level?: 'Durable' | 'Weak' | 'None' | 'Unverified'; reasons?: string[]; observed_at?: string; connected?: boolean; used_memory_bytes?: number | null; maxmemory_bytes?: number | null; maxmemory_policy?: string | null }
export interface Environment { id: string; organization_id: string; slug: string; name: string; status: string; credential_revision: number; observation: Observation }
export interface Counters { processed_total: number; completed_total: number; retries_total: number; delayed: number; dead: number }
export interface FleetRow { environment: Environment; observed_at: string; counters: Counters | null; error: string | null }
export interface Fleet { observed_at: string; environments: FleetRow[]; partial_failure: boolean }
export interface WorkflowNode { id: string; label: string; kind: string; status: string; duration: string; x: number; y: number; dependsOn: string[] }
export interface Workflow { id: string; name: string; status: string; description: string; nodes: WorkflowNode[] }
