import type { ManagementAction, ManagementResource } from '../types/management'

export interface ManagementRequest { path: string; method: 'POST' | 'PUT' | 'DELETE'; body: Record<string, unknown> }

/** The control-plane route and body for one change on a tenant page (src/endpoints/control_plane/management_endpoints.cr). */
export function managementRequest(resource: ManagementResource, value: ManagementAction): ManagementRequest {
  const base = `/v1/tenant/${resource}`, body = { ...value.body }
  switch (resource) {
    case 'access': {
      // PUT /v1/tenant/access/:id {email, role}: the server finds the member by email, so a new member (no id yet) uses
      // the fixed segment `new`.
      const id = value.id ?? 'new'
      return { path: `${base}/${encodeURIComponent(id)}`, method: value.action === 'remove' ? 'DELETE' : 'PUT', body }
    }
    case 'security':
      return value.action === 'revoke'
        ? { path: `${base}/tokens/${encodeURIComponent(value.id!)}`, method: 'DELETE', body }
        : { path: `${base}/tokens`, method: 'POST', body }
    case 'settings':
      return { path: base, method: 'PUT', body }
    default:
      return { path: base, method: 'POST', body }
  }
}
