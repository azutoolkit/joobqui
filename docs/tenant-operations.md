---
description: >-
  Creator reference for the portal's tenant management pages (members and roles, audit, security tokens, settings)
  and where the operations the hosted console used to carry live now.
icon: building-shield
---

# 🏢 Tenant management in the portal

The SaaS control plane (`joobqui` / `src/control.cr`) is the License & Deployment Portal. It does not connect to a
customer's Redis and runs no queue, job or workflow operations: hosted environment onboarding, the operations gateway,
fleet telemetry and portal alert rules were removed. Customers operate their queues and workflows in their licensed
self-hosted console (`joobqui-selfhosted`), which they connect by registering a deployment under **Deployments &
licensing** (`POST /v1/licensing/deployments`, a one-time `jq_lic_` key). The public description is
`docs/control-plane/portal/` (maintainer documentation; not on the website).

## Pages and roles

Every organization member has one role: `viewer`, `operator` or `admin` (`organization_memberships.role`). The role is
read on every request (`src/services/control_plane/auth.cr`), so a change applies at once.

| Page | Route | Who |
| --- | --- | --- |
| Members | `GET /v1/tenant/access`, `PUT`/`DELETE /v1/tenant/access/:id` | Admins list members with their role, add an existing active portal account by email with a role, change a role, remove a member. Your own membership cannot be changed (`409 self_membership_change`), so an organization keeps an admin. A demoted or removed member loses its control tokens and browser sessions in the organization; other organizations' memberships are untouched |
| Audit | `GET /v1/tenant/audit` | Operators and admins. Member changes are recorded as `access.add:<id>:<role>`, `access.role:<id>:<old>-><new>`, `access.remove:<id>` (ids and role names only) |
| Security | `GET /v1/tenant/security`, `POST`/`DELETE /v1/tenant/security/tokens[/:id]` | Everyone sees the sign-in policy and their own tokens; admins see the organization's tokens, issue 30-day organization-wide tokens (shown once) and revoke them |
| Settings | `GET`/`PUT /v1/tenant/settings` | Everyone reads the organization's name and slug; admins rename it with a compare-and-swap `revision` (`409 settings_changed`). The slug is not editable |

All writes go through `TenantManagement` (`src/services/control_plane/management.cr`: role checks, a per-account rate
limit, strict request contracts) and `PostgresManagement#change` (one transaction holding the organization row lock, so
membership edits and settings revisions are serialized), and each writes a `control_audit` row. Tokens limited to one
environment (made with the `token` CLI task) cannot use these organization-wide routes (`403
token_environment_restricted`).

## Where the old hosted pages went

Jobs, queues, the dead letter queue, workers, workflows (builds, archive, schedules) and alerts are pages of the
self-hosted console (`frontend/pages/`, `/api/v1`). The screenshots under `docs/previews/tenant-*.png` show the removed
hosted pages and are kept only as history.
