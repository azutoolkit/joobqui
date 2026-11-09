---
description: >-
  Every page of the self-hosted JoobQUI console, the role each needs, the
  public routes and the operations that need a console session.
icon: table-cells
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# Console pages and role permissions

*Reference · JoobQUI*

Roles, lowest to highest: `viewer`, `operator`, `admin`. By default a `GET` needs `viewer` and other methods need `operator`; the routes that need more or less say so in `GET /api/v1/openapi.json` (`x-required-role`). The console hides or disables what the caller's role cannot do; the server enforces it either way (`403 forbidden_role`).

## Console pages

The 16 entries of the console's navigation (`/ui/...`), with the roles of the API routes behind them:

| Page | Path | To view | To change | What changes |
| :--- | :--- | :--- | :--- | :--- |
| Overview | `/` | viewer | | |
| Queues | `/queues` | viewer | operator | pause, resume, clear, concurrency |
| Jobs | `/jobs` | viewer | operator | retry, delete |
| Dead letters | `/dlq` | viewer | operator | redrive, purge; export is viewer |
| Workers | `/workers` | viewer | | |
| Schedules | `/schedules` | viewer | operator | pause, resume, run now |
| Alerts | `/alerts` | viewer | operator (rules, acknowledge); admin (notification channels) | |
| Workflows | `/workflows` | viewer | operator; admin to re-pin a run | signal, query, update, cancel, terminate, cancel scope, retry step, redrive, bulk |
| Workflow schedules | `/workflow-schedules` | viewer | operator (pause, resume, trigger, backfill); admin (create, update, delete) | |
| Worker builds | `/workflow-builds` | viewer | admin | promote, re-pin, retire |
| Workflow archive | `/workflow-archive` | viewer | operator | replay |
| Access | `/access` | admin | admin | users, roles, API tokens |
| Audit | `/audit` | admin | | |
| Security | `/security` | viewer | viewer | the caller's own two-factor authentication |
| Settings | `/settings` | viewer | | |
| Documentation | outside link | anyone | | Opens `https://www.joobq.io/docs/` in a new tab; the console has no documentation pages (`/documentation` redirects there) |

Registering workflow search attributes (`POST /api/v1/workflow-attributes`) also needs admin.

## Public routes

No credentials needed:

| Route | Purpose |
| :--- | :--- |
| `GET /api/v1/capabilities` | Sign-up mode, single sign-on and features |
| `GET /api/v1/openapi.json`, `GET /api/v1/sdk/openapi.json` | The OpenAPI documents |
| `POST /api/v1/session`, `POST /api/v1/session/mfa` | Sign-in and the second factor |
| `POST /api/v1/accounts` | Sign-up, when `JOOBQUI_SIGNUP` is `invite` or `open` |
| `POST /api/v1/password/forgot`, `POST /api/v1/password/reset` | Password reset |
| `POST /api/v1/email/verify`, `POST /api/v1/email/resend` | Email confirmation |
| `GET /joobq/health/check` | Health check |

The console's sign-in pages (`/ui/login`, `/ui/signup`, `/ui/forgot`, `/ui/reset`, `/ui/verify`) are public too.

## Session-only operations

These refuse a stored API token, even an admin's, with `403 session_required`; they need a console session (or an admin environment token with `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true`):

- creating and revoking API tokens;
- changing a user (`PUT /api/v1/users/:id`) and erasing one (`POST /api/v1/users/:id/erase`);
- resetting another user's two-factor authentication;
- creating, changing and deleting notification channels (testing one needs admin, not a session).

## See also

- [Configure RBAC, SSO and MFA](../how-to/configure-rbac-sso-and-mfa.md)
- [Security model](../explanation/security-audit-and-redaction.md)
