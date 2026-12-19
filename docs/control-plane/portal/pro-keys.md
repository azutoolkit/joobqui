# Pro keys for builds before 0.9.0

From JoobQ 0.9.0 JoobQ Pro is part of the open-source `joobq` shard and checks no key: on a server of 0.9.0 or later
workflows, batches, rate limits, unique-job modes, latency percentiles and alerts are always available. A server or
`--worker` process built before 0.9.0 still checks a Pro key for every JoobQ Pro feature. For those builds the portal
still issues a Pro key at each licence check-in, and a 0.9.0 server still verifies it, stores it in Redis and passes it
on to the workers that join it. On 0.9.0 and later the key has no other effect. This page describes that key.

There are two kinds:

| Kind | How you get it | Where it runs | How long |
|---|---|---|---|
| Paid | Automatically: each check-in of a licensed deployment hands its server a Pro key | that deployment only (the key names it in its `dep` claim) | renewed by the check-ins, within the paid period |
| Trial | Automatically, during the organization's trial: **Start 14-day trial** on **Deployments & licensing** licenses one server, and each of its check-ins hands it a trial key | that deployment only (`dep`) | a day at a time, renewed by the check-ins, never past the trial's end; no grace. One trial per organization (`409 pro_trial_already_used` after that) |

There are no developer Pro keys. `POST /v1/licensing/pro-token` accepts only `{"type":"trial"}`; any other type answers
`422 invalid_pro_key_type`. The free offering is the open-source JoobQ library; the self-hosted console needs a
licence, which a trial is: `billing_accounts.trial_until`, with `state` `active` and `paid_until` at the same date, no
subscription and no override (`Ledger::RUNNING_TRIAL`). The call answers `token: null`: no key is handed out.

Starting the trial needs an organization admin and no payment, and is recorded in the audit log (`pro.key.trial`). A
trial ends by its date or by a paid subscription (`Ledger#update` clears `trial_until`); Checkout is open during it.
Until 23 November 2026 a trial was a 14-day key with no `dep`, pasted on the server: the portal no longer issues one,
and a server still honours one it holds until it expires.

## How a key is bound to a licence

Every Pro key names the organization it was issued to (`sub`). A paid key also names the deployment it was issued to
(`dep`), and so does a trial key the portal issues at a check-in. One signing key signs every customer's Pro keys, so the self-hosted server checks the
binding itself, in the web process and in every `--worker` process, against the licence the process runs with (the one
**Sign in with JoobQ** saved in the encrypted settings file in `/data`):

- a key whose `sub` is not the licence's organization is ignored;
- a key whose `dep` is not the licence's deployment is ignored (a paid key must carry one);
- a process with no licence, or one whose licence could not be signature-checked (no trust root compiled in), holds
  no key, whatever key it is given (`Settings#verified?`); a build before 0.9.0 then runs without Pro;
- a developer key (`typ` `developer`, minted by earlier versions of the portal) is refused, whatever `CRYSTAL_ENV` says.

The server looks for a key in this order and takes the first one that passes: the paid key delivered by the licence
check-in, then `JOOBQ_PRO_LICENSE`, then the file named by `JOOBQ_PRO_LICENSE_FILE` (a `--worker` that joined by token
looks at the key in its server's bundle first). Each key it skips is logged on one line with the reason (never the
key). The web process stores the delivered key in Redis and puts it in the worker-join bundle
(`Licensing::ProKeyBinding.current`). A `--worker` built before 0.9.0 reads it from Redis at start and again every 15
minutes, or takes it from its bundle when it joined by token, so it follows renewals and revocations. Such a worker
that reads Redis runs with the same `/data` volume and environment as the web process.

## When a key expires

Only a build before 0.9.0 is affected. It honours a paid key for 7 days after its expiry; after that it refuses new Pro
work (`402 pro_required` on a server) while runs in flight finish and rate limits and uniqueness keep working. A trial
key has no grace. A 0.9.0 server keeps an expired key of its own licence when no valid one replaces it, so that it
can still pass it on.

## Run a server on the trial

1. Click **Start 14-day trial**: the organization is licensed for one server until the date shown.
2. Connect the server (**Sign in with JoobQ** on its setup page, approved on **Connect a server**). It checks in like
   a paid server. On 0.9.0 or later that is all it needs. A build before 0.9.0 also gets its trial key at each
   check-in; its `--worker` processes take it from Redis as they take a paid key.

See [Licence and Pro key](../../site/operate/licence.md) and
[Licensing: Core and Pro](../../site/evaluate/licensing.md).
