---
description: Where a JoobQ Pro key comes from: the heartbeat of a licensed deployment, a 14-day trial, or a free developer key.
---

# Get a trial or developer Pro key

*Control plane · Pro · JoobQUI*

Every JoobQ Pro feature checks a Pro key (`JOOBQ_PRO_LICENSE`). There are three kinds:

| Kind | How you get it | Where it runs | How long |
| --- | --- | --- | --- |
| Paid | Automatically: each check-in of a licensed deployment hands its server a Pro key | anywhere | renewed by the check-ins, within the paid period |
| Trial | **Start 14-day trial** on **Deployments & licensing** | anywhere | 14 days, once per organization (`409 pro_trial_already_used` after that) |
| Developer | **Get developer key** on **Deployments & licensing** | anywhere except production (`CRYSTAL_ENV` or `JOOBQ_ENV` is `production`) | the portal's default key lifetime; the expiry is shown with the key |

Trial and developer keys need an organization admin, need no paid licence, and are recorded in the audit log
(`pro.key.trial`, `pro.key.developer`).

## Use a trial or developer key

1. Click the button. The key is shown once, with its expiry: **Copy Pro key**.
2. Set it as `JOOBQ_PRO_LICENSE` (or put it in a file named by `JOOBQ_PRO_LICENSE_FILE`) in every process that uses Pro:
   your Crystal workers and clients with joobq-pro, and a self-hosted server that has no Pro key from the portal.
3. Restart those processes: Pro objects are built at start, from the key there is then.

A licensed self-hosted deployment does not need this: its server gets a paid Pro key with its licence. See
[Install the licence and the Pro key](/docs/self-hosted/licence) and
[What runs without a Pro key](/docs/self-hosted/core-and-pro).
