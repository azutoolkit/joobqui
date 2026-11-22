# Stripe test-mode run: Pro monthly, Pro yearly, one extra deployment

A runbook for the person who owns the Stripe test account. It proves the "done when" of issue #65: in Stripe test mode
a Pro monthly and a Pro yearly purchase each give a licensed deployment, and an organization granted one extra
deployment can register a second server. Allow about 90 minutes. Nothing here touches live money.

Background: `OPERATIONS.md`, "Stripe" (prices, webhook, the extra-deployment steps) and `go-live.md`.

## 0. Before you start

You need:

- A Stripe **test-mode** account with the five prices below, and a **restricted test key** (`rk_test_...`) with write on
  Customers, Checkout Sessions and Customer portal, and read on Subscriptions, Invoices, Charges and Disputes.
- A **webhook endpoint** `https://app.joobq.io/billing/stripe/webhook`, API version `2024-06-20`, with the eight events
  `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`, `invoice.paid`,
  `invoice.payment_failed`, `charge.refunded`, `charge.dispute.created` and `checkout.session.completed` (the Terms acceptance); keep its signing secret (`whsec_...`).
- The portal running (Render service `joobqui-control-plane`) with Authly, mail and these variables set (`render.yaml`
  already holds the five price ids):

| Variable | Value for this run |
|---|---|
| `JOOBQUI_STRIPE_LIVE_MODE` | `false` |
| `JOOBQUI_STRIPE_SECRET_KEY` | the `rk_test_` key (secret file) |
| `JOOBQUI_STRIPE_WEBHOOK_SECRET` | the `whsec_` secret (secret file) |
| `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE` | `price_1UZctbDYoUbEa0Xr6BT66K0l` |
| `JOOBQUI_STRIPE_PRO_YEARLY_PRICE` | `price_1UZctbDYoUbEa0XrUQtpaaQU` |
| `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE` | `price_1UZd8ODYoUbEa0XrPswjLnRS` |
| `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE` | `price_1UZd2CDYoUbEa0XrxLBzXffi` |
| `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE` | `price_1UZd2CDYoUbEa0Xrqr4ZgwK3` |
| `JOOBQUI_SIGNUP_POLICY` | `open` (or create the accounts with `bootstrap` instead of signing up) |

Test cards (any future expiry, any CVC, any postal code):

| Card | Behaviour |
|---|---|
| `4242 4242 4242 4242` | succeeds |
| `4000 0000 0000 0341` | attaches, then the renewal charge fails |
| `4000 0000 0000 0259` | succeeds, then a dispute is raised |

In the service's Shell:

```bash
joobqui-control-plane doctor
```

Expect `"schema":"current"`, `"billing":"test"` and `"tiers":["pro_monthly","pro_yearly","enterprise_yearly","pro_extra_deployment_monthly","pro_extra_deployment_yearly"]`.
If `serve` refuses to start, the message names the variable (a price used twice, an add-on price without the Pro price of
its interval, a key whose mode disagrees with `JOOBQUI_STRIPE_LIVE_MODE`).

Two helper queries for the Shell (`psql "$DATABASE_URL"`); replace `ORG` with the organization's UUID, found with
`SELECT id, name, slug FROM organizations ORDER BY created_at DESC LIMIT 5;`:

```sql
SELECT tier, state, max_users, max_deployments, extra_deployments, sso_allowed, paid_until, subscription_id
  FROM billing_accounts WHERE organization_id = 'ORG';
SELECT created_at, actor, action, outcome FROM control_audit
  WHERE organization_id = 'ORG' ORDER BY created_at DESC LIMIT 10;
```

## 1. Pro monthly

1. Open `https://app.joobq.io/ui/?signup=1&plan=pro&billing=monthly` in a private window. Sign up with a fresh email
   and organization name, follow the verification mail, and sign in.
2. Open **Deployments & licensing**. Expect the plan picker with **Pro** selected and **Monthly · <!--price:pro.monthly-->$149<!--/price--> / month** chosen
   (the link's plan and period).
3. Click **Purchase Pro license**. In Stripe Checkout pay with `4242 4242 4242 4242`.
4. Back on the portal, expect **Paid license active** within a minute (the page confirms with Stripe while it waits).

**Expected**
- Billing query: `tier = pro`, `state = active`, `max_users = 0` (unlimited), `max_deployments = 1`,
  `extra_deployments = 0`, `sso_allowed = false`, `paid_until` about one month ahead (plus the 24-hour renewal margin).
- Audit query: a row `billing.subscription:sub_...` with outcome `active`.
- Stripe dashboard, Developers > Webhooks: the events for this payment show `200`.

If it does not activate: check the webhook deliveries (a `400 invalid_stripe_signature` means the wrong signing
secret), then the Render log for `billing_reconcile_unavailable`.

## 2. Pro yearly

Repeat section 1 with **another** new organization (an organization cannot hold two subscriptions) and the link
`...?signup=1&plan=pro&billing=yearly`. Expect **Yearly · <!--price:pro.yearly-->$1,490<!--/price--> / year** preselected, and the same results with
`paid_until` about one year ahead.

## 3. One extra deployment

Use the monthly organization from section 1 (`ORG`). Its slot count is 1.

1. **Before the grant, a second server is refused.** Register two servers at different addresses, for example with two
   enrollment tokens (Deployments & licensing > Enrollment tokens, "Only for this address" set to
   `https://one.example.com` and `https://two.example.com`) and a JoobQUI server for each started with
   `JOOBQUI_ENROLLMENT_TOKEN` (see `docs/how-to/get-a-licence-and-connect.md`). The first connects. The second fails with
   `deployment_limit_reached` (HTTP 409).
2. **Add the add-on item in Stripe.** Dashboard > Customers > the customer > its subscription > Update subscription >
   Add product: *JoobQ Pro: extra deployment*, the **monthly** price, quantity `1`. Stripe bills every item of
   a subscription on one interval, so a yearly subscription takes the yearly add-on price.
3. Wait for the webhook (or run any portal action). **Expected:** the page still says **Paid license active** and
   `tier` is still `pro`: a Pro item plus an add-on item of the same interval is licensed. (If it turns unpaid, the
   `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_*_PRICE` variable is missing or the interval differs.)
4. **Grant the slot.** In the service's Shell:

   ```bash
   joobqui-control-plane platform:extra-deployments ORG 1
   ```

   Expect `{"organization_id":"ORG","extra_deployments":1,"max_deployments":2}`.
5. Connect the second server again (a new enrollment token, or approve its device code). **Expected:** it connects.
   A third server at a new address is refused with `deployment_limit_reached`.

**Expected, in the database**
- Billing query: `max_deployments = 2`, `extra_deployments = 1`.
- Audit query: a `platform.extra_deployments` row with outcome `0->1`.
- Trigger one more Stripe event (for example change the item quantity in Stripe and back): `max_deployments` stays `2`
  (the grant survives a re-read).

**No cap:** `platform:extra-deployments ORG 4` on this Pro organization is accepted (`extra_deployments` becomes `4`,
`max_deployments` `5`); only an N above 100 is refused (`invalid_extra_deployments`). Set it back to `1` afterwards.

To remove the grant: `platform:extra-deployments ORG 0`. Only Pro takes extras; a manual licence is refused.

## 4. Rules to spot-check (optional, 30 minutes)

Use the Stripe dashboard on the section 1 organization, on a **test clock** where noted. After each step run the billing
query.

| Step | Expect |
|---|---|
| Cancel the subscription at period end | `state` stays `active` until `paid_until`, then the licence ends |
| Refund the last payment (Payments > Refund) | access ends at once (`charge.refunded`) |
| Card `4000 0000 0000 0259`, then the dispute | access ends at once (`charge.dispute.created`) |
| Test clock: advance past the period end with card `4000 0000 0000 0341` | still active for `JOOBQUI_BILLING_GRACE_DAYS` (7) from the period start, then `unverified`; a connected server keeps checking in meanwhile |
| Test clock: advance a paid yearly subscription past its period end | the renewal is paid, `paid_until` moves a year on |
| Put the **yearly** add-on item on a **monthly** subscription (not possible in Stripe's own UI; skip) | would license nothing: mixed intervals are refused |

## 5. Clean up

Test customers do not exist in live mode. Before going live, remove the test organizations (or start live on a
database with no test purchases), replace all five price ids and the two secrets with live ones, and set
`JOOBQUI_STRIPE_LIVE_MODE=true` (`OPERATIONS.md`, "Going live").

## 6. Report back

Write down, for each of sections 1 to 3: pass or fail, the billing query output, and the webhook delivery status. Attach
any failing Render log lines (they never contain keys). A failure in section 3 step 3 (add-on turns the licence unpaid)
points at `StripeGateway#licensed_item`; a failure at step 5 points at `Ledger#platform_set_extra_deployments`.
