# Trial and paid Pro keys

<ProNote feature="Every JoobQ Pro feature" />

Every JoobQ Pro feature checks a Pro key. There are two kinds:

| Kind | How you get it | Where it runs | How long |
|---|---|---|---|
| Paid | Automatically: each check-in of a licensed deployment hands its server a Pro key | that deployment only (the key names it in its `dep` claim) | renewed by the check-ins, within the paid period |
| Trial | **Start 14-day trial** on **Deployments & licensing** | the deployments of the organization it was issued to | 14 days, once per organization (`409 pro_trial_already_used` after that) |

There are no developer Pro keys. `POST /v1/licensing/pro-token` accepts only `{"type":"trial"}`; any other type answers
`422 invalid_pro_key_type`. The free offering is the open-source JoobQ Core library; the self-hosted console needs a
paid licence, and Pro is tried with the trial key.

The trial key needs an organization admin, needs no paid licence, and is recorded in the audit log (`pro.key.trial`).

## How a key is bound to a licence

Every Pro key names the organization it was issued to (`sub`). A paid key also names the deployment it was issued to
(`dep`); a trial key has no `dep`. One signing key signs every customer's Pro keys, so the self-hosted server checks the
binding itself, in the web process and in every `--worker` process, against the licence key the process runs with
(`JOOBQUI_LICENSE` or `JOOBQUI_LICENSE_FILE`):

- a key whose `sub` is not the licence's organization is ignored;
- a paid key whose `dep` is not the licence's deployment is ignored;
- a process with no licence key, or one whose licence key could not be signature-checked (no trust root compiled in)
  or that runs on the older `JOOBQUI_SAAS_*` settings (ids typed into the environment), runs without Pro, whatever key
  it is given (`Settings#verified?`);
- a developer key (`typ` `developer`, minted by earlier versions of the portal) is refused, whatever `CRYSTAL_ENV` says.

The server looks for a key in this order and takes the first one that passes: the paid key delivered by the licence
check-in, then `JOOBQ_PRO_LICENSE`, then the file named by `JOOBQ_PRO_LICENSE_FILE`. Each key it skips is logged on one
line with the reason (never the key). The web process stores the delivered paid key in Redis; `--worker` processes read
it from there at start and again every 15 minutes, so they follow renewals and revocations. A worker that should run Pro
therefore needs the same licence key as the web process.

## Use a trial key

1. Click **Start 14-day trial**. The key is shown once, with its expiry: **Copy Pro key**.
2. Set it as `JOOBQ_PRO_LICENSE` (or put it in a file named by `JOOBQ_PRO_LICENSE_FILE`) on a self-hosted deployment of
   the same organization, in the web process and the `--worker` processes. Each needs the deployment's licence key too.
3. Restart those processes: a key set by hand is read from the environment a process starts with. (The paid key a
   deployment's check-in delivers needs no restart for `--worker` processes: they take it from Redis within a minute,
   `ProKeyBinding.refresh`, and start metrics and alert evaluation then.)

A licensed self-hosted deployment with a paid Pro entitlement does not need this: its server gets the paid key with its
licence. See [Licence and Pro key](../../site/operate/licence.md) and
[Licensing: Core and Pro](../../site/evaluate/licensing.md).
