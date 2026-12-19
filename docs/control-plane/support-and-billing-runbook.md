# Support and billing runbook

For the person who answers `support@joobq.io` and runs the portal (Render service `joobqui-control-plane`). It covers
the cases that need a human: extra deployments, Enterprise licences, and billing problems. Issue #76.
Background: `OPERATIONS.md` ("Stripe"), `docs/control-plane/stripe-test-runbook.md` (the test-mode run),
`docs/site/licensing/manage.md` (what customers read).

Every command below runs in the service's Shell as `joobqui-control-plane <command>`. The `platform:*` commands and
`billing:attach-customer` write a `control_audit` row with actor `cli:platform:<operating system user>` (for example `cli:platform:alice`); `member-add` writes one with actor
`deployment-operator`, action `membership.grant`; `doctor` writes nothing.
A customer administrator's Checkout and billing-portal calls write a row too (actor `account:<id>`, action `billing.checkout` with the plan key,
or `billing.portal`), so a payment that nobody remembers starting can be traced to a sign-in.

## 0. Tools

Find an organization (`ORG` is its UUID) by a member's email (lower case) or by Stripe customer:

```sql
SELECT o.id, o.name, o.slug FROM organizations o
  JOIN organization_memberships m ON m.organization_id = o.id
  JOIN accounts a ON a.id = m.account_id WHERE a.email = 'name@example.com';
SELECT organization_id FROM billing_accounts WHERE customer_id = 'cus_...';
```

Read its licence and its recent history (`psql "$DATABASE_URL"`):

```sql
SELECT tier, state, in_arrears, manual_override, max_deployments, extra_deployments, paid_until,
       customer_id, subscription_id, verified_at
  FROM billing_accounts WHERE organization_id = 'ORG';
SELECT created_at, actor, action, outcome FROM control_audit
  WHERE organization_id = 'ORG' ORDER BY created_at DESC LIMIT 20;
```

`doctor` checks the service, not an organization: `"billing":"live"` (or `"test"`) and the `tiers` it sells. For
the add-on it must list `pro_extra_deployment_monthly` and `pro_extra_deployment_yearly`.

A customer's own server reports its side with `./joobqui license:status` and `./joobqui license:refresh`.

## 1. Support

| Item | Value |
|---|---|
| Address | `support@joobq.io` |
| Response time, Pro | Email, a reply within 2 business days (proposed in #76: the owner confirms before it is quoted to a customer) |
| Response time, Enterprise | As agreed in the order form (proposed in #76: the owner confirms) |
| Who answers, and who covers | [DECISION NEEDED: owner] |

Do not quote a response time to a customer until the owner has confirmed the two rows above and filled the last one.

## 2. Extra deployments, Pro (manual)

A Pro licence has 1 deployment (server slot). Each extra one is <!--price:pro.extraMonthly-->$75<!--/price--> a month, or <!--price:pro.extraYearly-->$750<!--/price--> a year on a yearly plan. The
customer asks by mail; nothing is self-serve (the add-on price is never sold in Checkout).

**No cap.** A customer gets as many extras as they ask for (owner decision, 2026-11-19; it replaced the limit of 3 decided in
azutoolkit/joobqui#81 and built in #94). `platform:extra-deployments` takes 0 to 100 for Pro: 100 is a technical ceiling
shared with the database check and the add-on quantity the portal reads, not a product limit, and a larger N is refused
with `invalid_extra_deployments`. Beyond 100 is a custom quote (section 3).

1. Find `ORG` and read the licence (section 0). It must be `tier = pro`, `state = active`, `manual_override = false`. A
   manual licence refuses extras (`manual_override_active`); Enterprise too (`extra_deployments_pro_only`).
2. Run `joobqui-control-plane doctor`: `tiers` lists both extra-deployment prices. If not, set
   `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE` / `..._YEARLY_PRICE` first, or the add-on item below makes the
   subscription license nothing.
3. In Stripe, open the customer's subscription, Update subscription, Add product *JoobQ Pro: extra production
   deployment*. Pick the price of the subscription's interval (monthly price on a monthly plan, yearly price on a
   yearly one) and set the quantity to the **total** number of extras.
4. Wait for the webhook. The licence must stay `state = active`, `tier = pro`. If it turns `unverified`, the interval or
   the price variable is wrong (`OPERATIONS.md`, "Extra deployments").
5. Grant the slots with the same total:

   ```bash
   joobqui-control-plane platform:extra-deployments 2f6c1b0e-7a41-4d3a-9c52-0b8e5f1d7a90 2
   ```

   Output: `{"organization_id":"2f6c...","extra_deployments":2,"max_deployments":3}`. N is 0 to 100 and sets the
   total, it does not add. The number is not read from Stripe: keep the two equal.
6. Check it took effect:
   - billing query: `extra_deployments = 2`, `max_deployments = 3`;
   - audit query: a `platform.extra_deployments` row, outcome `old->new` (for example `0->2`);
   - the customer connects the new server; a server beyond the limit gets `409 deployment_limit_reached` (how to
     test it with two servers: section 6).
7. Mail the customer: the extra deployments are active and billed on their subscription.

**Change or remove.** Rerun the command with the new total and change the Stripe quantity to match. To remove all:
`platform:extra-deployments ORG 0`, then remove the item in Stripe. Tell the customer first: servers beyond the new
limit stop renewing, newest first, and their consoles answer `402`. The grant survives renewals, plan switches within
Pro and a cancelled subscription, so on a cancellation run `... ORG 0` too. A move to Enterprise clears them by itself
(`max_deployments` becomes 100, audit `platform.extra_deployments` by `stripe`, outcome `n->0`); remove the Stripe item.

## 3. Enterprise

Enterprise is <!--price:enterprise.yearly-->$9,000<!--/price--> a year, billed annually: unlimited seats, 100 deployments, single sign-on, no instance limit.
Beyond 100 deployments it is a custom quote.

### 3.1 Commands

| Command | Use it to | Example |
|---|---|---|
| `platform:grant-license ORG TIER [DAYS]` | Give `pro` or `enterprise` by hand. `DAYS` 1 to 36500, default 365, counted from now. Sets the tier's default limits (enterprise: 100 deployments), `manual_override = true`. Rerun it to renew (it resets `paid_until`; extra deployments granted to a Pro organization are kept). Audit `license.override`, outcome the tier | `platform:grant-license 2f6c1b0e-7a41-4d3a-9c52-0b8e5f1d7a90 enterprise 365` |
| `platform:clear-override ORG` | End a manual grant; Stripe evidence decides again, and with no subscription there is no licence. Audit `platform.license.clear_override`, outcome `success` or `unchanged` | `platform:clear-override 2f6c1b0e-...` |
| `billing:attach-customer ORG CUSTOMER_ID` | Record the Stripe customer that bills an organization made outside Checkout, replacing the `manual:<org>` placeholder. Refused when another organization holds it (`customer_already_attached`). Audit `billing.customer.attach` | `billing:attach-customer 2f6c1b0e-... cus_QxY12AbCdEf34` |
| `platform:pro-key-ttl ORG DAYS` | Lifetime of newly issued Pro keys for one customer, 1 to 3650, or `default` to clear. Keys already issued keep their expiry. Only servers and workers built before 0.9.0 use the key. Audit `platform.pro_key_ttl` | `platform:pro-key-ttl 2f6c1b0e-... 30` |
| `platform:instance-limit ORG N` | Soft limit of instances per licence (0 unlimited, up to 1000, or `default`). Raise it for a customer with many replicas; it only flags and mails unless `JOOBQUI_INSTANCE_LIMIT_ENFORCE=true`. Audit `platform.instance_limit` | `platform:instance-limit 2f6c1b0e-... 5` |
| `platform:extra-deployments ORG N` | Section 2 | `platform:extra-deployments 2f6c1b0e-... 2` |

A manual licence is not updated by Stripe events or maintenance. A customer with a subscription who is granted by
hand stays as granted until `platform:clear-override`.

### 3.2 Beyond 100 deployments

`platform:grant-license` has no deployments argument, and `platform:extra-deployments` refuses Enterprise. The only
way to set `max_deployments` is the platform override, `PATCH /v1/platform/organizations/ORG/license` (a platform admin
session with `console:write`), body fields `tier`, `state`, `max_users`, `max_deployments`, `sso_allowed`, `paid_until`
(RFC 3339). Send `paid_until`: without it the licence has no end date and never counts as paid. Audit
`platform.license.override`. Known defect: the console's Platform page (`frontend/console/pages/platform.vue`) sends
`status` and `manual_override`, which `PlatformLicenseOverrideRequest` does not have, and that type is
`JSON::Serializable::Strict`, so the page's call is refused by construction. Use the `PATCH` call directly. The ledger
call is covered by `spec/control_plane/licensing_spec.cr`.

### 3.3 From "Talk to us" to a licence

1. **Quote.** Agree users (unlimited), deployments (100, or more), term and price. The published price starts at <!--price:enterprise.yearly-->$9,000<!--/price--> a year.
2. **Order form.** Send it for signature; keep the signed copy with the Stripe customer.
3. **Organization.** The only commands that create an organization are the portal's sign-up and `bootstrap`. Never use
   `bootstrap` for a customer: it makes the account a platform admin and gives a 100-deployment manual Enterprise
   licence. The customer signs up on the portal (needs `JOOBQUI_SIGNUP_POLICY=open`, as in `stripe-test-runbook.md`
   section 0; `render.yaml` sets `closed`) and follows the mailed verification link. [DECISION NEEDED: owner] how a
   customer signs up while the policy is `closed`. Note `ORG` (section 0). To add more people to it:
   `member-add ORG EMAIL USERNAME admin`. A new account gets the password in `JOOBQUI_BOOTSTRAP_PASSWORD` (12 to 72
   bytes, the same for every account it creates): have them change it.
4. **Stripe customer.** Create the customer in Stripe (or use theirs: if the billing query already shows a `cus_...`,
   that one), then attach it before any subscription exists. Stripe events are matched to an organization by
   `customer_id`; an event for an unattached customer is ignored for good.

   ```bash
   joobqui-control-plane billing:attach-customer 2f6c1b0e-7a41-4d3a-9c52-0b8e5f1d7a90 cus_QxY12AbCdEf34
   ```

   It creates the billing row (or replaces the `manual:<org>` placeholder) with `verified_at` empty. Nothing is read
   from Stripe yet: the row has no `subscription_id`, so only a later Stripe event for that customer starts the read.
5. **Subscription.** Create a subscription for that customer with the Enterprise yearly price and collection method
   **Send invoice**. Its `customer.subscription.created` event stores the `subscription_id`; `invoice.paid` makes the
   portal read it again.
6. **Payment.** The portal licenses a subscription only when its latest invoice is paid with a positive amount, on a
   configured price, and carries a paid, un-refunded, un-disputed charge. Paid on the hosted invoice page by card (test:
   `4242 4242 4242 4242`; in test mode finalize a draft invoice first if Stripe still shows it as a draft), there is a charge. Marked paid out of band ("Mark as paid"), there should be none, so it
   licenses nothing; section 6 tests both cases. [UNVERIFIED] whether Stripe attaches a charge to an invoice paid by
   bank transfer.
7. **Licence.** Read the billing query. `state = active`, `tier = enterprise`, `paid_until` a year out: done, and Stripe
   renews it. Otherwise, once the invoice is really paid, license by hand for the term the customer paid for:

   ```bash
   joobqui-control-plane platform:grant-license 2f6c1b0e-7a41-4d3a-9c52-0b8e5f1d7a90 enterprise 365
   ```

   From then on `manual_override = true` and Stripe events are ignored. For a custom price (not the configured
   Enterprise price) always license by hand: an unknown price licenses nothing.
8. **Check.** Billing query: `tier = enterprise`, `state = active`, `max_deployments = 100`, `paid_until` set, and
   `manual_override` true only if you granted by hand. Audit: `billing.customer.attach`, then a
   `billing.subscription:sub_...` row (outcome `active`) or `license.override`.
9. **Renewal.** The portal sends no renewal mail (its notices are connect, reconnect, enrollment, token and
   instance-count mails). A manual licence ends at `paid_until`. [DECISION NEEDED: owner] how many days before the end to
   contact the customer. List what is coming up:

   ```sql
   SELECT organization_id, tier, paid_until FROM billing_accounts
     WHERE manual_override ORDER BY paid_until;
   ```

   For a manual licence: when the renewal invoice is paid, rerun `platform:grant-license ORG enterprise DAYS`.

## 4. Billing cases

Stripe events the portal reads: `customer.subscription.created|updated|deleted`, `invoice.paid`,
`invoice.payment_failed`, `charge.refunded`, `charge.dispute.created`. A paid period runs 24 hours past its end (the
renewal margin). Servers see a change at their next check-in, within 15 minutes; workers and the SDK gateway keep
running whatever the licence says.

| Case | What the customer sees | Check | Do |
|---|---|---|---|
| Refund | After a full refund of the latest payment, access ends at once: the portal says "Paid self-hosted license required" and servers answer `402 paid_license_required` after their next check-in. A partial refund changes nothing | Billing query: `state = unverified`. Stripe: the charge shows refunded. Audit: `billing.subscription:sub_...` outcome `unverified` | [DECISION NEEDED: owner] the refund policy (who may refund, when, how much). Refund in Stripe (Payments, Refund). To keep a customer running after refunding, there is no switch: `platform:grant-license` for a stated period, a deliberate manual decision |
| Dispute | Same as a full refund: access ends at once | Stripe dashboard, Disputes; billing query as above | Answer the dispute in Stripe. No code reinstates a licence when a dispute is won. [UNVERIFIED] whether Stripe's charge then stops reading `disputed`; check the billing query after the next event, else decide on a manual grant |
| Failed payment (renewal) | Active for `JOOBQUI_BILLING_GRACE_DAYS` (7) from the start of the unpaid period, then servers answer `402`. The portal licensing page offers the billing portal | Billing query: `in_arrears = true` while in grace; audit outcome `grace`, later `unverified`. After grace a row can still read `state = active` until the next Stripe event or re-read (stale subscriptions about every 6 hours): compare `paid_until` with `now()`; past it counts as unpaid. Stripe: subscription `past_due`, invoice open | Ask the customer to update the card in the billing portal: "Upgrade or change plan" on the licensing page while in grace, "Manage Stripe billing & renewals" once grace has ended (not "Purchase Pro license", which starts a new Checkout). Once the invoice is paid the next event restores `active` (servers within 15 minutes, or at once with `./joobqui license:refresh`) |
| Plan change, monthly to yearly, no add-on | Customer does it in the billing portal (Pro monthly and Pro yearly only) | Billing query after the webhook: `paid_until` moved, `tier = pro` | Nothing |
| Plan change with an extra-deployment add-on | The customer cannot do it: the billing portal has no quantity or add-on change | Stripe: the subscription's items | In one Stripe update, change both items to the new interval (base price and add-on price). Mixed intervals read as unlicensed, so never change one item alone. Check `state = active`, `extra_deployments` unchanged |
| Cancellation | Customer cancels at period end in the billing portal. Licence runs to the end of the paid period, then servers answer `402`. A subscription cancelled at once in Stripe ends access at once | Billing query: `state = active` until `paid_until`; it turns `unverified` only at the next Stripe event or re-read (about every 6 hours), so compare `paid_until` with `now()` | If it had extras, run `platform:extra-deployments ORG 0` (the grant survives cancellation) |
| Paid but unlicensed | Portal says "Paid self-hosted license required"; servers `402` | See the list below | See the list below |

**Paid but unlicensed.** Work down the list and stop at the first hit:

1. Stripe, Developers, Webhooks, deliveries: any non-200? `400 invalid_stripe_signature` means the wrong
   `JOOBQUI_STRIPE_WEBHOOK_SECRET`. Resend the event from Stripe.
2. Billing query: `customer_id` is `cus_...`, not `manual:<org>` (a hand-made organization needs
   `billing:attach-customer`). `manual_override = true` means Stripe is ignored: decide, then `platform:clear-override`.
3. The subscription must be `active`, in the right mode (test or live, matching `JOOBQUI_STRIPE_LIVE_MODE`), with exactly one
   base item (Pro or Enterprise price, quantity 1) and only add-ons of the same interval. An unknown price, two base items
   or mixed intervals license nothing.
4. The latest invoice must be paid with a positive amount and a paid, un-refunded, un-disputed charge. A trial or a
   $0 invoice does not count.
5. Render log: `billing_reconcile_unavailable` means Stripe could not be read; the portal retries on the next read
   (evidence older than 60 seconds) and in maintenance (older than 6 hours).
6. Still wrong and the customer did pay: `platform:grant-license ORG TIER DAYS` as a stopgap (audit it, note why), then
   fix the cause and `platform:clear-override ORG` so Stripe decides again.

## 5. Help articles: what exists

The ten topics support expects customers to ask about, and the page that answers each today. Do not write the
articles here.

| Topic | Page |
|---|---|
| Server will not connect | `docs/site/troubleshooting/licence.md` ("Connecting the server does not finish", "409 deployment_limit_reached", "The Approve button is missing"); `docs/site/licensing/register.md` |
| Licence shows unpaid | `docs/site/troubleshooting/licence.md` ("402 paid_license_required"); `docs/site/licensing/manage.md` ("Change or cancel") |
| Payment failed | `docs/site/troubleshooting/licence.md` ("A renewal failed"); `docs/site/licensing/manage.md` |
| Moving a deployment to a new address | `docs/site/operate/configuration.md` has one paragraph (disconnect, change the address, restart, connect again); changed address: `docs/site/licensing/manage.md` ("Move a server to a new address"); same address on new hardware: `docs/site/licensing/manage.md` ("Replace a server") |
| Rotating keys | Server secrets: `docs/site/operate/secrets.md`; automation client secret: `docs/site/licensing/access.md`; licence credentials: `docs/site/licensing/register.md` ("Reconnect a running server") |
| Upgrading | `docs/site/operate/upgrading.md` |
| Console answers 402 | `docs/site/troubleshooting/licence.md` ("402 paid_license_required"); `docs/site/reference/errors.md`. `402 pro_required` comes only from a server built before 0.9.0 |
| Adding a deployment | Connecting a server: `docs/site/licensing/manage.md` ("Connect a server"); extra deployment: `docs/site/licensing/manage.md` ("Ask for an extra deployment") |
| Cancelling | `docs/site/licensing/manage.md` ("Change or cancel") |
| Invoices and tax ids | `docs/site/licensing/manage.md` ("Invoices and tax IDs") |

## 6. Done when

Someone who has not done this follows only this runbook, in Stripe test mode (`doctor` shows `"billing":"test"`), and
reaches both results below. Record pass or fail and the query output, as in `docs/runbooks/stripe-billing-test-mode.md`
section 8.

1. **Extra deployment.** Buy Pro monthly for a test organization (`stripe-test-runbook.md` section 1), then follow
   section 2: one add-on item, `platform:extra-deployments ORG 1`. For the servers, follow
   `docs/runbooks/stripe-billing-test-mode.md` section 6 and `docs/how-to/get-a-licence-and-connect.md`: two
   enrollment tokens restricted to different origins, one server each; before the grant the second is refused with
   `409 deployment_limit_reached`. Pass when `max_deployments = 2`, `extra_deployments = 1`, a
   `platform.extra_deployments` row reads `0->1`, and the second server connects.
2. **Enterprise licence.** For a second test organization, follow section 3.3 with the test Enterprise price
   (`price_1UZd8ODYoUbEa0XrPswjLnRS`): sign-up, `billing:attach-customer`, a subscription set to Send invoice, the
   invoice paid. Run it twice, once paid on the hosted invoice page with `4242 4242 4242 4242` (expect a licence from
   the subscription alone) and once with "Mark as paid" (expect none, then `platform:grant-license`). Pass when the
   billing query reads `tier = enterprise`, `state = active`, and a server connects (steps in item 1, and
   `docs/how-to/get-a-licence-and-connect.md`). Write down which case licensed
   the organization without a grant.
3. **Cleanup.** Run `platform:extra-deployments ORG 0` and `platform:clear-override ORG` on the test organizations.
