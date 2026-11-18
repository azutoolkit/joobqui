# JoobQ Pro keys

<ProNote feature="Every JoobQ Pro feature" />

The licence lets you run the server. A **JoobQ Pro key** is a second, short-lived key that turns on the Pro features:
workflows, alerts, rate limiting and the rest of the [Pro features index](/reference/pro-index). This page is where a
key comes from and how long it lasts; what Pro adds is in [Licensing: Core and Pro](/evaluate/licensing).

## Two kinds

| | Paid key | Trial key |
|---|---|---|
| How you get it | Automatically, with each check-in of a licensed server | **Start 14-day trial** on **Deployments & licensing** |
| Who can get it | A server whose licence includes Pro | An admin, once per organization. It needs no paid licence |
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

## Use the trial key

1. On **Deployments & licensing**, choose **Start 14-day trial**. The key is shown once, with its expiry: choose
   **Copy Pro key**.
2. On a connected server of the same organization, set it as `JOOBQ_PRO_LICENSE`, or put it in a file named by
   `JOOBQ_PRO_LICENSE_FILE`.
3. Restart the server: a key set by hand is read when the process starts.

A second trial for the same organization is refused (`409 pro_trial_already_used`).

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
