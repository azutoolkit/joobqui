# Incident template: the hosted portal

Copy this file into the incident's issue or document, fill it in as you go, and keep it after the incident. It is for
the hosted portal (`app.joobq.io`, the website, Stripe billing); a customer's own server has its own runbook in
`OPERATIONS.md`. The alerts and who is paged are in `OPERATIONS.md`, "Monitoring and alerting for the portal"; the status
page wording and components in its "Status page" subsection. `[OWNER: ...]` is for the owner to fill once, before launch.

## 1. Open

| Field | Value |
|---|---|
| Incident id | `INC-YYYYMMDD-N` |
| Opened (UTC) | |
| How we learned | alert name / customer report / Stripe notice |
| Components affected | Portal API, Sign-in, Licence check-in, Stripe webhooks, Website |
| Severity | `[OWNER: the scale, e.g. SEV1 portal down for everyone, SEV2 one component, SEV3 degraded]` |
| Status page entry | link |

## 2. Roles

One person can hold several roles in a small team; name them anyway, so nobody assumes someone else is doing it.

| Role | Who | Does |
|---|---|---|
| Incident lead | | Decides, keeps the timeline, calls the end |
| Fixer | | Works on the portal, Render, the database; says what they are about to change before changing it |
| Communications | | Status page and customer replies, on the schedule below |

Paged by `[OWNER: tool]`; escalation after `[OWNER: minutes]` to `[OWNER: who]`.

## 3. Tell customers

Post on the status page within `[OWNER: response target]` of the page, then at least every `[OWNER: interval]` until
resolved, even when nothing changed. Always say what keeps working: customers fear for their jobs first.

What is true during a portal outage (from the code, `OPERATIONS.md`, "What a portal outage does to customers"):
- Their workers keep running and jobs are processed: the SDK gateway does not ask the portal, Crystal workers do not
  check in, JoobQ Core needs no key.
- A console server that checked in before the outage keeps its console for up to 7 days. Pro features need no key on
  0.9.0 or later; a server built before 0.9.0 keeps them for the life of its current Pro key (8 days by default from
  its last renewal).
- **A console server restarted during the outage locks its console until the portal is back** (its workers still run).
  Ask them not to restart console servers.
- Signing in with JoobQ, connecting a new server and buying need the portal.

First post (adapt):

> **Investigating.** The JoobQ portal is not answering for some customers since [time UTC]. Your servers and workers
> keep running and jobs are not affected. A server that checked in before the outage keeps its console for up to 7
> days; please do not restart your console servers until this is resolved. Signing in with JoobQ, connecting new
> servers and purchases may fail meanwhile. Next update by [time UTC].

Per component (Licence check-in, Stripe webhooks, Sign-in, Website, Scheduled maintenance), add the one-sentence variant
from `OPERATIONS.md`, "Status page", to the first post; keep the sentences about workers and restarts.

Count the days. A console server's 7-day grace runs from its own last successful check-in, so consoles begin to lock
about 7 days after the outage began (at once for a server restarted during it). From day 5, say in every update how many
days of grace remain and what is being done.

Reply to a customer who writes in: the same facts, their deployment's last check-in time if you can see it, and the
status page link. Never send a secret, a token or another customer's data.

Resolved post:

> **Resolved.** The portal has been working again since [time UTC]. Servers renew at their next check-in, within 15
> minutes, or at once with `./joobqui license:refresh`. [What happened to purchases, renewals or sign-ups made during
> the outage.] A review follows.

## 4. Timeline

UTC, one line each: what was seen, what was decided, what was changed (with the command or Render setting), who.

| Time (UTC) | Who | What |
|---|---|---|
| | | Alert fired / first report |
| | | Acknowledged |
| | | First status page post |
| | | Cause identified |
| | | Change made |
| | | `/health/ready` answers `200` again |
| | | Resolved post |

Things to capture while they are fresh: `doctor` output, `/health/ready` and `/health/live` answers, Render deploy and
event history, the log lines that alerted (no secrets), the Stripe webhook delivery list, the two queries of
`OPERATIONS.md` (stale subscriptions, silent deployments).

## 5. Close

- [ ] `/health/ready` answers `200` and the uptime checks are green
- [ ] The stale-subscriptions query returns 0; Stripe shows no failed deliveries left to resend
- [ ] The silent-deployments query is back to its usual level
- [ ] If the database was restored: the post-restore list in `OPERATIONS.md`, "Backups and recovery for the portal"
- [ ] Resolved post published; customers who wrote in have an answer

## 6. Post-incident review

Within `[OWNER: days]`, blameless: the question is what let it happen and what let it last, not who.

- **Summary:** two or three sentences a customer could read.
- **Impact:** duration (first failure to resolved), components, customers and servers affected (how counted), consoles
  that locked, purchases or renewals delayed, data lost (if a restore: the recovery point actually lost).
- **Detection:** how long from the first failure to the page; was the right alert the one that fired.
- **Response:** time to acknowledge, to the first post, to the fix, against the targets in `OPERATIONS.md`.
- **Cause:** what failed, and why it could.
- **What went well / what did not.**
- **Actions:** each an issue with an owner and a date; at least one about detection or the runbook if either fell short.

| Action | Issue | Owner | Due |
|---|---|---|---|
| | | | |
