# Trial and paid Pro keys

<ProNote feature="Every JoobQ Pro feature" />

Every JoobQ Pro feature checks a Pro key. There are two kinds:

| Kind | How you get it | Where it runs | How long |
|---|---|---|---|
| Paid | Automatically: each check-in of a licensed deployment hands its server a Pro key | that deployment only (the key names it in its `dep` claim) | renewed by the check-ins, within the paid period |
| Trial | Automatically, during the organization's trial: **Start 14-day trial** on **Deployments & licensing** licenses one server, and each of its check-ins hands it a trial key | that deployment only (`dep`) | a day at a time, renewed by the check-ins, never past the trial's end; no grace. One trial per organization (`409 pro_trial_already_used` after that) |

There are no developer Pro keys. `POST /v1/licensing/pro-token` accepts only `{"type":"trial"}`; any other type answers
`422 invalid_pro_key_type`. The free offering is the open-source JoobQ Core library; the self-hosted console needs a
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
- a process with no licence, or one whose licence could not be signature-checked (no trust root compiled in), runs
  without Pro, whatever key it is given (`Settings#verified?`);
- a developer key (`typ` `developer`, minted by earlier versions of the portal) is refused, whatever `CRYSTAL_ENV` says.

The server looks for a key in this order and takes the first one that passes: the paid key delivered by the licence
check-in, then `JOOBQ_PRO_LICENSE`, then the file named by `JOOBQ_PRO_LICENSE_FILE`. Each key it skips is logged on one
line with the reason (never the key). The web process stores the delivered paid key in Redis; `--worker` processes read
it from there at start and again every 15 minutes, so they follow renewals and revocations. A worker that should run Pro
therefore runs with the same `/data` volume and environment as the web process.

## Run a server on the trial

1. Click **Start 14-day trial**: the organization is licensed for one server until the date shown.
2. Connect the server (**Sign in with JoobQ** on its setup page, approved on **Connect a server**). It checks in like
   a paid server and gets its trial key each time; `--worker` processes take it from Redis as they take a paid key.

See [Licence and Pro key](../../site/operate/licence.md) and
[Licensing: Core and Pro](../../site/evaluate/licensing.md).
