# Sources for `docs/site/evaluate/security-and-reliability.md` (ticket #119)

Each claim of the brief and where it comes from. A claim without a source was removed. JoobQ Core facts were re-read
at the pinned release, tag v0.7.2 (2026-11-18): the two known gaps, the retry rule and `OWNER_TTL = 30.seconds` hold.

| Section | Claim | Source |
|---|---|---|
| 1 | Components and what Redis and PostgreSQL hold | `docs/site/evaluate/architecture.md` |
| 1 | Check-in fields: origin, active_users, version, instance_id, worker_count, pro_features | `src/services/licensing/client.cr` (heartbeat body) |
| 1 | worker_count and pro_features are sent empty | `src/services/licensing/client.cr` (defaults; no assignment in `src/`) |
| 1 | Every 15 minutes | `src/services/licensing/client.cr` (`interval = 15.minutes`) |
| 1 | No payloads or queue names sent | the six fields are the whole body; `docs/site/licensing/index.md` |
| 1 | Connect sends origin, name, version, public key | `src/services/bootstrap/joobq_connect.cr` |
| 1 | SMTP STARTTLS; webhooks and audit streaming https only, internal addresses refused, no redirects | `src/services/smtp_client.cr`, `docs/site/develop/alerts.md`, `docs/site/operate/audit-streaming.md` |
| 1 | Never "no telemetry" | `website/MAINTAINING.md` |
| 2 | Console grace 7 days after a successful check-in | `src/services/licensing/client.cr` (`GRACE_WINDOW`) |
| 2 | SDK gateway not gated by the licence | `src/handlers/licensed_gate.cr` |
| 2 | Pro key 8 days, 7 days of grace, lapsed rules, disabled drops the key | `docs/site/licensing/pro-keys.md`, `src/services/licensing/client.cr`, joobq-pro `docs/licensing.md` |
| 2 | A restart during an outage has no console grace | `OPERATIONS.md` (portal outage) |
| 2 | Portal sign-in and connecting need the portal; local accounts do not | `OPERATIONS.md` |
| 3 | At least once; handlers idempotent | `docs/site/develop/index.md`, `docs/site/best-practices.md` |
| 3 | SDK lease 30 s, renewed, requeue with a retry used or dead-letter | `docs/site/develop/index.md` |
| 3 | Crystal: per-process list with a heartbeat | joobq `docs/explanation/reliability-and-recovery.md` |
| 3 | Retry: random wait between 1 s and an exponential cap of 1 hour, 3 retries, non-retryable | joobq `docs/explanation/retries-and-dead-letters.md`, `src/joobq/middlewares/retry.cr` |
| 3 | Dead letters kept unless retention is set | `JOOBQUI_DLQ_RETENTION_DAYS` (`docs/site/operate/retention.md`) |
| 3 | The two known gaps; `noeviction` | joobq `docs/explanation/reliability-and-recovery.md` ("Known gaps") |
| 3 | No Sentinel or Cluster; managed single endpoint works | `docs/site/operate/scale/capacity.md` |
| 3 | No throughput figure, no SLA | `website/MAINTAINING.md`; Terms section 10 |
| 4 | Sealed fields AES-256-GCM, key rotation, what is not encrypted | `docs/site/develop/encryption.md` |
| 4 | Masking by name | `src/services/api/job_payload.cr`, `docs/site/evaluate/security.md` |
| 4 | Secrets at rest AES-256-GCM; hashes; bcrypt | `src/services/api/notifications/secret_box.cr`, `docs/site/evaluate/security.md`, `src/models/account_record.cr` |
| 4 | Settings file AES-256-GCM; same-volume key limit | `src/services/bootstrap/store.cr` |
| 4 | Redis TLS, verified by default; console TLS at the customer's proxy | `docs/site/reference/configuration.md`, `docs/site/operate/deploy/proxy.md` |
| 4 | Session cookie encrypted, signed, Secure, HttpOnly, 60 minutes, revoked at sign-out, custom header | `lib/session/src/stores/cookie_store.cr`, `src/initializers/session.cr`, `docs/site/evaluate/security.md` |
| 5 | Roles, two-factor, tokens as SHA-256 hashes, SDK token | `docs/site/evaluate/security.md`, `docs/site/reference/roles.md` |
| 5 | OIDC with PKCE; Enterprise only | `src/services/api/sso/flow.cr`, `src/services/licensing/contracts.cr` |
| 5 | Sign-in 5 per 5 minutes | `src/services/api/resources/session.cr` |
| 5 | Audit rules, 365 days, not tamper-proof | `docs/site/operate/auditing.md`, `website/MAINTAINING.md` |
| 5 | Audit streaming, Enterprise, at least once | `docs/site/operate/audit-streaming.md` |
| 6 | Licence RS256, Pro key Ed25519, compiled-in public keys | `src/services/licensing/trusted_keys.cr`, `src/services/licensing/pro_token.cr` |
| 6 | Binding to organization and deployment | `src/services/licensing/pro_key_binding.cr` |
| 6 | Signed check-ins; a cloned volume still checks in | `src/services/licensing/installation_key.cr` |
| 7 | Contact, latest release only, no bounty | `SECURITY.md`, `website/public/.well-known/security.txt` |
| 8 | No certification | `website/src/legal/data-processing-addendum.md` ("none are claimed here") |
| 8 | No SAML | no occurrence in `src/`, `docs/site/` |

## Not claimed, on purpose

- Response targets for vulnerability reports: `SECURITY.md` marks them as proposals (ticket #71).
- A supported-versions policy beyond "the latest release" (ticket #79).
- Anything about the Content Security Policy: it allows `unsafe-inline` and `unsafe-eval`.
- The third known gap of joobq 0.7.2 (queue names that extend another's, during an upgrade from 0.5): it concerns
  only an upgrade from 0.5, which no new buyer does.

## Review against the open security tickets (2026-11-18)

| Ticket | What it says | Effect on the brief |
|---|---|---|
| #72 | The licensing, entitlement and billing code has had no independent review | Section 8 now says no outside audit or penetration test has been done |
| #106 | Low and info findings of the first-pass review. T4: a server created by the register API, or without a public key, checks in with its secret alone. T6: the licence shares the RS256 identity key. G7: the live stream stays open after a lapse | Section 6 says check-ins are authenticated with the secret and signed, not "always signed"; nothing else in the brief contradicts a finding |
| #64 | Redis TLS host name check | Done in the code and the docs (`README.md`, `OPERATIONS.md`, `src/initializers/redis/config.cr`); the ticket is still open. The brief's "chain and host name checked" stands |
| #98 | Raw OpenSSL text at boot; uncapped setup checks | No claim of the brief touches either |

## Decided by the owner (2026-11-18)

- The licence stays signed with RS256; the brief says RS256 for the licence and Ed25519 for the Pro key.
- Single sign-on is an Enterprise feature: the feature matrix (`docs/features.yml`), `operate/access.md`,
  `evaluate/security.md` and `evaluate/licensing.md` now say so.
- `docs/site/licensing/index.md` lists the six check-in fields the code sends.
- Security reports go to support@joobq.io; there is no security@ mailbox.

## Still open

- Nothing.
