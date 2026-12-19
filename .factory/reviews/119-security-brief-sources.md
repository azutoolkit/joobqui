# Sources for `docs/site/evaluate/security-and-reliability.md` (ticket #119)

Each claim of the brief and where it comes from. A claim without a source was removed. JoobQ Core facts were re-read
at the pinned release, tag v0.7.2 (2026-11-18): the two known gaps, the retry rule and `OWNER_TTL = 30.seconds` hold.

| Section | Claim | Source |
|---|---|---|
| 1 | Components and what Redis and PostgreSQL hold | `docs/site/evaluate/architecture.md` |
| 1 | The server makes no outbound call to JoobQ; no licence key, no telemetry, no update check | no outbound call to a JoobQ host in `src/` (what opens connections: `src/services/api/notifications/egress.cr`, `src/services/smtp_client.cr`, `src/services/bootstrap/join.cr`, `src/workflows/frontend_e2e.cr`); `src/self_hosted.cr` (licence variables are ignored with a warning) |
| 1 | The console loads nothing from another site | `src/handlers/stack.cr` (the console's Content-Security-Policy), `src/handlers/script_policy.cr` |
| 2 | Nothing of ours is needed at run time; the image, the SDKs and the documentation are what is fetched from us | `deploy/selfhosted.compose.yml` (the image), `docs/site/develop/index.md` (SDK installs) |
| 1 | SMTP STARTTLS; webhooks and audit streaming https only, internal addresses refused, no redirects | `src/services/smtp_client.cr`, `docs/site/develop/alerts.md`, `docs/site/operate/audit-streaming.md` |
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
| 5 | OIDC with PKCE | `src/services/api/sso/flow.cr` |
| 5 | Sign-in 5 per 5 minutes | `src/services/api/resources/session.cr` |
| 5 | Audit rules, 365 days, not tamper-proof | `docs/site/operate/auditing.md`, `website/MAINTAINING.md` |
| 5 | Audit streaming, at least once | `docs/site/operate/audit-streaming.md` |
| 6 | MIT licensed; no feature held back for a paid edition | `LICENSE`, `sdks/*/LICENSE`; `GET /api/v1/capabilities` (`siem_streaming` and `pro` always true) |
| 6 | Release images signed with cosign (keyless), with an SBOM and build provenance | `.github/workflows/release-image.yml` |
| 7 | Contact, latest release only, no bounty | `SECURITY.md`, `website/public/.well-known/security.txt` |
| 8 | No certification | `website/src/legal/data-processing-addendum.md` ("none are claimed here") |
| 8 | No SAML | no occurrence in `src/`, `docs/site/` |

## Not claimed, on purpose

- Response targets for vulnerability reports: `SECURITY.md` marks them as proposals (ticket #71).
- A supported-versions policy beyond "the latest release" (ticket #79).
- The third known gap of joobq 0.7.2 (queue names that extend another's, during an upgrade from 0.5): it concerns
  only an upgrade from 0.5, which no new buyer does.

## Review against the open security tickets (2026-11-18)

| Ticket | What it says | Effect on the brief |
|---|---|---|
| #72 | The licensing, entitlement and billing code has had no independent review | That code is gone. Section 8 says no outside audit or penetration test has been done |
| #106 | Low and info findings of the first-pass review of the licensing code (T4, T6, G7) | None applies any more: the server has no licence, no check-in and no licence gate |
| #64 | Redis TLS host name check | Done in the code and the docs (`README.md`, `OPERATIONS.md`, `src/initializers/redis/config.cr`); the ticket is still open. The brief's "chain and host name checked" stands |
| #98 | Raw OpenSSL text at boot; uncapped setup checks | No claim of the brief touches either |

## Decided by the owner

- 2026-11-18: security reports go to support@joobq.io; there is no security@ mailbox.
- 2026-12: JoobQUI is free and MIT licensed, with no licence, no licence portal and no billing. The brief's sections 1, 2,
  6 and 8 were rewritten for that, and the rows of this file that cited the licensing code were removed.

## Still open

- Nothing.
