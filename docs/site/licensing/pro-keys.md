# The trial, and JoobQ Pro keys for servers before 0.9.0

This page holds two things: the organization's 14-day trial, and the JoobQ Pro key.

**A server at 0.9.0 or later needs no JoobQ Pro key.** JoobQ Pro (workflows, batches, rate limits, the release modes of
unique jobs, latency percentiles and alerts) is part of the open-source `joobq` shard from JoobQ 0.9.0, and a running
server always has it. The licence is the one key such a server deals with: see [How licensing works](/licensing/).
A server or a worker built before 0.9.0 still needs a Pro key, and the portal still issues it: see
[Servers before 0.9.0](#servers-before-0-9-0).

## Start the trial

On **Deployments & licensing**, choose **Start 14-day trial**. The organization is then licensed for one server until
the date the page shows. There is no key to copy. An organization gets one trial; a second is refused
(`409 pro_trial_already_used`), and an organization that already has a licence has nothing to try
(`409 subscription_already_active`). The organization's admins get a mail when the trial starts, 3 days before it ends,
and when it ends.

## Run a server on the trial

A trial server is connected like a paid one, and that is all there is to do:

1. Install the server as the [Quickstart](/quickstart) describes: it starts from the trial.
2. On the setup page choose **Sign in with JoobQ** and approve the code on the portal, as in
   [Register a server](/licensing/register).
3. Finish the setup page as usual.

What the trial gives, and what it does not:

| | During the trial |
|---|---|
| Console, SDK gateway, jobs, workers | Yes |
| Workflows, batches, rate limits | Yes |
| Servers | One. A second server is refused (`409 deployment_limit_reached`) |
| Accounts | Local accounts and **Sign in with JoobQ**; no single sign-on |
| How long | 14 days from the start of the trial. The console shows the days left |

The server checks in every 15 minutes like any licensed server, and the console keeps its usual
[7 days offline](/operate/licence).

**When the trial ends** nothing needs a restart, and nothing is deleted:

- the console answers `402 paid_license_required`; its Settings page stays reachable;
- workers keep running jobs and workflows through the SDK gateway.

**To continue,** buy a plan on the portal's **Deployments & licensing** page, before or after the trial ends. The
server is already connected: it picks the paid licence up at its next check-in. Your data, accounts and settings stay.

::: details A trial key from before 23 November 2026
Until then a trial was a key you pasted on the setup page or set as `JOOBQ_PRO_LICENSE`. A key issued that way keeps
working, on a server that never connects, until its 14 days are over. The portal no longer issues one.
:::

## Servers before 0.9.0 {#servers-before-0-9-0}

Until 0.8, JoobQ Pro was a separate library that refused new Pro work without a **JoobQ Pro key**: a second,
short-lived key beside the licence. A server or a worker built before 0.9.0 runs that library and still needs the key.
Once the server and its workers are at 0.9.0 or later the key has no effect, and the rest of this page does not apply.

- **The portal still issues the key** with each licence check-in. You never copy it.
- **A server at 0.9.0 or later stores it and passes it on** to workers that joined by token, so a worker built before
  0.9.0 keeps its Pro features beside a newer server.
- **A key works only where it was issued**: a key from another organization, or another server's paid key, is ignored
  and the server logs a line saying why.

| | Paid key | Trial key |
|---|---|---|
| Who gets it | A licensed server | The one server of an organization on its 14-day trial |
| How long | 8 days, never past the paid period plus 7 days. Renewed at every check-in | 1 day, never past the end of the trial. Renewed at every check-in |
| After it expires | Honoured for 7 more days, then lapsed | Lapsed at once |

A server before 0.9.0 turns its Pro features on when it starts, with the key it has then, and
`GET /api/v1/capabilities` reports `"pro": true` under `features` while it has one. A server at 0.9.0 or later always
reports `pro: true` and `pro_lapsed: false`: the two fields are kept for consoles and SDKs built earlier.

## When a key expires

This section describes a server before 0.9.0. A server at 0.9.0 or later has no Pro key to expire: when its licence
lapses, its console answers `402 paid_license_required` and the SDK gateway keeps serving
([How licensing works](/licensing/#what-happens-when-things-go-wrong)).

A key that is not renewed runs out by itself. That happens to a server whose licence is unpaid, to a server that
cannot reach the portal for longer than its key lasts, and to a trial server's key when the trial ends. The server keeps
the last key it has, for itself and its workers.

| The key | When | What works |
|---|---|---|
| Valid | Before its expiry | Everything |
| In its grace | A paid key, for 7 days after its expiry | Everything. Each start logs a warning with the date the grace ends |
| Lapsed | A paid key after the grace; a trial key from its expiry | Work already accepted finishes; new Pro work is refused |

The grace survives restarts: it is counted from the key's expiry, not from when the process started.

On a lapsed key no job fails because of the licence:

- **Keeps working:** workflow runs already in flight finish, after a restart too, with their child runs and
  continue-as-new successors; signals, cancels and reads; rate limits, unique jobs and timeouts.
- **Refused with `402 pro_required`** (the message says when the key expired): starting a workflow run; creating,
  changing, resuming, triggering or backfilling a workflow schedule (pausing and deleting one are allowed); creating a
  batch or adding a member to one; Pro metrics and alerting.
- **Workflow schedules do not fire.** They are kept. Once a valid key is back, fire times still inside the schedule's
  catch-up window (60 seconds by default) run, older ones are counted as missed, and a backfill over that range runs
  what the lapse skipped.

The console keeps its workflow pages and shows a banner, and `GET /api/v1/capabilities` reports
`features.pro_lapsed: true` with `pro: false`. The server works these out when it starts: one that was running when
its key lapsed keeps reporting `pro: true` (its calls are refused correctly all the same), and after a renewal the
banner stays until the web process is restarted.

## When Pro turns off

On a server before 0.9.0, Pro is off when the server has no key at all:

- **The server is disabled in the portal, or the portal refuses its credentials.** The server drops its key at once, for
  itself and its workers.
- **The portal withdrew the key**: a successful check-in brought none.
- **No key was ever given**, or the key was issued to another organization or server.

An unpaid licence is not on this list: the server keeps its key, which then expires as described above.

Then:

- SDK calls that need Pro answer `402 pro_required`, rate limits and the two release modes of unique jobs included;
- the console's workflow and alert pages are not served after the next start;
- jobs, queues, schedules and dead letters keep working.

Upgrading the server and its workers to 0.9.0 or later ends all of this: see
[Moving to JoobQ 0.9](/operate/upgrading#moving-to-joobq-0-9). For the answers an older server gives, see
[402 pro_required](/troubleshooting/licence#_402-pro-required).
