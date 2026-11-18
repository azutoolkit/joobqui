# JoobQ Pro keys

<ProNote feature="Every JoobQ Pro feature" />

The licence lets you run the server. A **JoobQ Pro key** is a second, short-lived key that turns on the Pro features:
workflows, alerts, rate limiting and the rest of the [Pro features index](/reference/pro-index). This page is where a
key comes from and how long it lasts; what Pro adds is in [Licensing: Core and Pro](/evaluate/licensing).

## Two kinds

| | Paid key | Trial key |
|---|---|---|
| How you get it | Automatically, with each check-in of a licensed server | **Start 14-day trial** on **Deployments & licensing** |
| Who can get it | A server whose licence includes Pro | An admin, once per organization. It needs no paid licence, and a new server can run on it alone |
| Where it works | The one server it was issued to | The servers of the organization it was issued to |
| How long | 8 days, never past the paid period plus 7 days. Renewed at every check-in | 14 days |
| After it expires | Honoured for 7 more days, then lapsed | Lapsed at once |
| You handle it | Never | Once: you copy it to the server |

There are no free or developer Pro keys. The free offering is the open-source JoobQ Core library.

## The paid key

```mermaid
sequenceDiagram
  participant S as Your server
  participant P as Portal
  loop every 15 minutes
    S->>P: check-in
    P-->>S: licence renewed · Pro key, good for 8 days
  end
  Note over S: the portal becomes unreachable
  Note over S: Pro stays on while the last key lasts: up to 8 days
  Note over S: then 7 more days of grace
  Note over S: then only new Pro work is refused. Core keeps working
```

- **A new server has Pro from its first start**: it checks in before it starts its Pro features.
- **If Pro is bought after the server started**, restart the server once.
- **A key works only where it was issued**: a key from another organization, or another server's paid key, is ignored
  and the server logs a line saying why.

## Start the trial

On **Deployments & licensing**, choose **Start 14-day trial**. The key is shown once, with its expiry: choose
**Copy Pro key**. An organization gets one trial; a second is refused (`409 pro_trial_already_used`). The organization's
admins get a mail when the trial starts, 3 days before it ends, and when it ends.

## Try a server on the trial key

A server that was never connected to a licence can run on the trial key alone. No card, no licence, and the server
does not contact the portal.

1. Install the server as the [Quickstart](/quickstart) describes, skipping the purchase.
2. On the setup page, after the setup code, choose **Trying JoobQ? Use your 14-day trial key instead** and paste the
   key. Or set it before the first start as `JOOBQ_PRO_LICENSE`, or in a file named by `JOOBQ_PRO_LICENSE_FILE`.
3. Finish the setup page as usual.

What the trial server has, and what it does not:

| | On the trial key |
|---|---|
| Console, SDK gateway, jobs, workers | Yes |
| JoobQ Pro: workflows, batches, rate limits | Yes |
| Accounts | Local accounts only: no **Sign in with JoobQ**, no single sign-on |
| How long | Until the key expires, 14 days after the trial started. The console shows the days left |

Only a genuine trial key starts a server this way: the setup page refuses a paid key or a key it cannot verify
(`422 invalid_trial_key`) and a trial key that has already expired (`422 trial_key_expired`). A server that already has
a licence keeps using it.

**When the trial ends** nothing needs a restart, and nothing is deleted:

- the console answers `402 paid_license_required`; its Settings page stays reachable;
- workers keep running plain jobs through the SDK gateway;
- JoobQ Pro follows [the lapsed-key rules](#when-a-key-expires): workflow runs in flight finish, rate limits and unique
  jobs keep working, and starting a new workflow run answers `402 pro_required` with the date the key expired. A trial
  key has no grace.

**To continue,** buy a plan on the portal, then connect the server under **Settings → Licence**, the same way a server
is [registered](/licensing/register). Your data, accounts and settings stay; the licence replaces the trial key when
the server restarts.

## Use the trial key on a licensed server

A server that already has a licence without JoobQ Pro can use the trial key for Pro alone:

1. Set the key as `JOOBQ_PRO_LICENSE`, or put it in a file named by `JOOBQ_PRO_LICENSE_FILE`.
2. Restart the server: a key set by hand is read when the process starts.

## Check it worked

```sh
curl -sS https://jobs.example.com/api/v1/capabilities
```

answers `"pro": true` under `features`, with no sign-in. The console's workflow and alert pages appear.

## When a key expires

A key that is not renewed runs out by itself. That happens to a server whose licence is unpaid, to a server that
cannot reach the portal for longer than its key lasts, and to a trial key at the end of its 14 days. The server keeps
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

Pro is off when the server has no key at all:

- **The server is disabled in the portal, or the portal refuses its credentials.** The server drops its key at once, for
  itself and its workers.
- **The portal withdrew the key**: a successful check-in brought none.
- **No key was ever given**, or the key was issued to another organization or server.

An unpaid licence is not on this list: the server keeps its key, which then expires as described above.

Then:

- SDK calls that need Pro answer `402 pro_required`, rate limits and the two release modes of unique jobs included;
- the console's workflow and alert pages are not served after the next start;
- jobs, queues, schedules and dead letters keep working.

See [402 pro_required](/troubleshooting/licence#_402-pro-required).
