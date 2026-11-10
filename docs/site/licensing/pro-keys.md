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
  Note over S: then Pro turns off. Core keeps working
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

## When Pro turns off

When the licence is unpaid, the server is disabled, or the key runs out, the server drops its Pro key and its next
start comes up without Pro. Until then:

- SDK calls that need Pro answer `402 pro_required`;
- the console's workflow and alert pages are not served;
- jobs, queues, schedules and dead letters keep working.

See [402 pro_required](/troubleshooting/licence#_402-pro-required).
