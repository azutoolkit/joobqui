# Security and reliability brief

One page for a team deciding whether to run JoobQ: where your data goes, what depends on us, what is guaranteed and what
is not. Every statement here describes what the software does today; the linked pages have the detail. Print this page
from your browser to keep a copy.

## 1. What runs where

Everything runs in your network. We host nothing your deployment depends on.

```mermaid
flowchart LR
  subgraph yours [Your network]
    app[Your apps: SDK workers and producers]
    server[JoobQ server: console, API, SDK gateway]
    redis[(Redis)]
    pg[(PostgreSQL)]
    app -->|HTTPS, SDK token| server
    server --> redis
    server --> pg
  end
```

- **Redis** holds queues, jobs, dead letters, workflow histories and leases. **PostgreSQL** holds accounts, API token
  hashes, the audit log and notification channels. Both are yours. See [Architecture](/evaluate/architecture).
- **The server contacts no service of ours.** There is no licence check, no check-in and no telemetry: nothing about
  your deployment, your jobs or your accounts is sent to us.
- **Other outbound connections are ones you configure:** your mail server (STARTTLS), your alert webhooks, your
  OpenID Connect provider, your log collector for audit streaming. Webhook and audit-streaming addresses must be
  `https`; internal addresses are refused and redirects are not followed.

## 2. What depends on us

Nothing at run time. JoobQ, JoobQ Pro and JoobQUI are open source software under the MIT License. The server needs no
licence key, never calls home, and every feature is on in every deployment. You depend on us only for new releases:
the container image and the SDK packages you already have keep working whatever happens to us.

## 3. Delivery guarantees

- **At least once.** A job is delivered at least once, so a handler can run twice. Make handlers idempotent.
  Nothing in JoobQ delivers exactly once, and no queue can make a payment or an email happen exactly once.
- **A worker that dies loses no job.** An SDK worker holds each task under a lease (30 seconds by default) that it
  renews while it works. A lease that is not renewed returns the task to its queue with one retry used, or to the dead
  letters when none is left. Crystal workers keep the jobs they hold in a list of their own with a heartbeat; another
  process takes the list over once the heartbeat has been silent for 30 seconds.
- **Retries.** A failed job is retried after a random wait of between one second and an exponential cap (at most one
  hour), three times by default. An error marked non-retryable goes to the dead letters at once.
- **Dead letters** are kept until you re-drive or delete them, or until the retention you set.

What is not guaranteed:

- **Timing.** No job is promised to run within a given time.
- **Two known gaps in crash recovery of Crystal workers.** If the reply to a claim is lost on the way from Redis, the job waits in that
  process's list until the process restarts. And two processes with the same host name and process id (containers on
  host networking, each running as process 1) share one list: give each container its own host name.
- **A Redis that evicts keys** can drop queues: set its eviction policy to `noeviction`.
- **Redis Sentinel and Redis Cluster** are not supported. A managed Redis with one endpoint and its own failover works.
- **Throughput.** We publish no throughput figure and offer no service-level agreement.

See [Jobs](/develop/jobs), [Dead letters](/develop/dead-letters) and [Best practices](/best-practices).

## 4. Data protection

- **Sealed job fields.** Fields you mark are encrypted with AES-256-GCM before the job is stored, so Redis never holds
  them in plain text. Keys are yours (`JOOBQUI_PAYLOAD_KEYS`) and rotate without downtime: add the new key first. The
  job's name, its queue and its other fields are not encrypted, and the fields travel in plain text from your app to
  the gateway, so reach the gateway over HTTPS. See [Payload encryption](/develop/encryption).
- **Masking.** Values whose name looks like a credential (password, secret, token, key, authorization, cookie and the
  like) are masked in every answer of the console and its API. The match is by name and deliberately generous.
- **Secrets at rest.** Notification-channel addresses and keys and two-factor secrets are sealed with AES-256-GCM
  under `JOOBQUI_SECRETS_KEY`. API tokens and recovery codes are stored as hashes only, passwords as bcrypt hashes.
  The server's saved settings file is encrypted with AES-256-GCM; when its key sits on the same volume, that protects
  a copy of the file, not someone who can read the whole volume.
- **In transit.** TLS to Redis is supported, with the certificate chain and host name checked by default. TLS for the
  console and the gateway is terminated by your own proxy. See [Secrets](/operate/secrets).
- **Sessions.** The session cookie is encrypted, signed, `Secure` and `HttpOnly`, lasts 60 minutes by default counted
  from sign-in, and is revoked on the server at sign-out. A state-changing request from a browser must carry a custom
  header, which a cross-site form cannot send.

## 5. Access control and audit

- **Three roles** (viewer, operator, admin) on every route. See [Roles and permissions](/reference/roles).
- **Two-factor authentication** (TOTP with recovery codes), which you can require per role.
- **Single sign-on** with OpenID Connect (authorization code with PKCE), mapping your provider's groups to roles.
  SAML is not supported.
- **API tokens** are created and revoked in the console, stored as SHA-256 hashes, and stop working at once when
  revoked. Workers use one separate token that can call only the SDK gateway.
- **Sign-in is throttled:** five attempts per five minutes, with limits on two-factor attempts too.
- **Audit log.** Every state-changing call is recorded. A change to who has access, or to what protects it, is written
  as an intent first and is refused if that cannot be written. A row never holds a request body, a password, a token,
  a code or an address. Rows are kept 365 days by default. We do not call the log tamper-proof: it is a table in your
  PostgreSQL. See [Auditing](/operate/auditing).
- **Audit streaming** to your log collector, at least once.
  See [Audit streaming](/operate/audit-streaming).

## 6. Licence

JoobQ, JoobQ Pro and JoobQUI are released under the MIT License: you may use, copy, modify and redistribute them, and
they come with no warranty. The source is public, so you can read and build exactly what you run.

## 7. Reporting a vulnerability

Write to the security contact in the repository's `SECURITY.md` and in `/.well-known/security.txt` on joobq.io.
Please report privately and give us time to fix before publishing. We fix security issues in the latest release.
We have no bug bounty.

## 8. What we do not have

- No SOC 2 or ISO 27001 report, and no other certification.
- No independent security audit or penetration test yet.
- No service-level agreement, no warranty and no paid support plan.
- No Redis Sentinel or Redis Cluster support.
- No SAML: single sign-on is OpenID Connect only.

The licence text is in the repository's `LICENSE` file; the website's legal pages are linked in the footer of
[joobq.io](https://www.joobq.io/).
