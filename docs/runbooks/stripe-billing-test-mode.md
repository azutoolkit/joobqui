# Runbook: test the Stripe billing plans in test mode

**Purpose:** prove the "done when" of issue #65: in Stripe test mode a Pro monthly and a Pro yearly purchase each give a
licensed deployment, and an organization granted one extra deployment can register a second server.

**Who:** the owner of the Stripe test account and the Render service `joobqui-control-plane`.
**Time:** about 90 minutes. **Money:** none, everything here is test mode.
**Related:** `OPERATIONS.md` ("Stripe"), `docs/control-plane/stripe-test-runbook.md` (the long form with the expected
database rows), `docs/control-plane/go-live.md`.

Tick each box as you go. Stop at the first failure and use "If something fails" at the end.

## 1. Stripe dashboard (switch to Test mode first)

- [ ] **Prices exist.** Product catalog shows these five, none with a trial. If an id differs from the one below, use
      yours in section 2.

  | Plan | Lookup key | Price | Id in `render.yaml` |
  |---|---|---|---|
  | Pro monthly | `pro_monthly` | <!--price:pro.monthly-->$149<!--/price--> / month | `price_1UZctbDYoUbEa0Xr6BT66K0l` |
  | Pro yearly | `pro_yearly` | <!--price:pro.yearly-->$1,490<!--/price--> / year | `price_1UZctbDYoUbEa0XrUQtpaaQU` |
  | Enterprise yearly | `enterprise_yearly` | <!--price:enterprise.yearly-->$9,000<!--/price--> / year | `price_1UZd8ODYoUbEa0XrPswjLnRS` |
  | Extra deployment monthly | `pro_extra_deployment_monthly` | <!--price:pro.extraMonthly-->$75<!--/price--> / month | `price_1UZd2CDYoUbEa0XrxLBzXffi` |
  | Extra deployment yearly | `pro_extra_deployment_yearly` | <!--price:pro.extraYearly-->$750<!--/price--> / year | `price_1UZd2CDYoUbEa0Xrqr4ZgwK3` |

- [ ] **Restricted key** (Developers > API keys > Create restricted key), `rk_test_...`: write on Customers, Checkout
      Sessions and Customer portal; read on Subscriptions, Invoices, Charges and Disputes.
- [ ] **Webhook** (Developers > Webhooks) at `https://app.joobq.io/billing/stripe/webhook`, API version `2024-06-20`,
      with these eight events: `customer.subscription.created`, `customer.subscription.updated`,
      `customer.subscription.deleted`, `invoice.paid`, `invoice.payment_failed`, `charge.refunded`,
      `charge.dispute.created`, `checkout.session.completed` (the Terms acceptance). Copy the signing secret (`whsec_...`).
- [ ] **Terms and Privacy URLs** (Settings > Public details): `https://www.joobq.io/terms` and `https://www.joobq.io/privacy`.
      Only then set `JOOBQUI_STRIPE_TERMS_CONSENT=true`: Stripe refuses to create a Checkout session with the Terms
      checkbox until both are set. With it on, Checkout shows the checkbox and the completed session records the acceptance.
- [ ] **Customer portal:** cancel at period end only; plan switching only between Pro monthly and Pro yearly, no
      quantity change; links to `/terms` and `/privacy`.
- [ ] **Stripe Tax** on (Checkout sends `automatic_tax`).

## 2. Render variables (service `joobqui-control-plane` > Environment)

Set the two secrets (they are `sync: false` in `render.yaml`, so the Blueprint does not fill them):

| Variable | Value |
|---|---|
| `JOOBQUI_STRIPE_SECRET_KEY` | the `rk_test_...` key |
| `JOOBQUI_STRIPE_WEBHOOK_SECRET` | the `whsec_...` secret |

Check the rest, which `render.yaml` already sets:

| Variable | Value |
|---|---|
| `JOOBQUI_STRIPE_LIVE_MODE` | `false` |
| `JOOBQUI_BILLING_GRACE_DAYS` | `7` |
| `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE` | Pro monthly price id |
| `JOOBQUI_STRIPE_PRO_YEARLY_PRICE` | Pro yearly price id |
| `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE` | Enterprise yearly price id |
| `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE` | extra deployment monthly price id |
| `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE` | extra deployment yearly price id |
| `JOOBQUI_SIGNUP_POLICY` | `open` for this run (or create the accounts with `bootstrap`) |

The portal also needs the Authly keys, `JOOBQUI_SECRETS_KEY` and SMTP from `OPERATIONS.md` ("Portal domain, identity,
mail and Stripe"); sign-up mails a verification link.

`serve` refuses to start when: the key is `sk_live`/`rk_live` while `LIVE_MODE=false`; a price id is used twice; an
add-on price has no Pro price of its interval; or only one of the key and the prices is set.

- [ ] Redeploy finished. In the Render Shell:

  ```bash
  joobqui-control-plane doctor
  ```

  Expect `"schema":"current"`, `"billing":"test"` and the five tiers `pro_monthly`, `pro_yearly`,
  `enterprise_yearly`, `pro_extra_deployment_monthly`, `pro_extra_deployment_yearly`.

Helper queries for the Shell (`psql "$DATABASE_URL"`). Find an organization with
`SELECT id, name, slug FROM organizations ORDER BY created_at DESC LIMIT 5;` and replace `ORG`:

```sql
SELECT tier, state, max_users, max_deployments, extra_deployments, sso_allowed, paid_until, subscription_id
  FROM billing_accounts WHERE organization_id = 'ORG';
SELECT created_at, actor, action, outcome FROM control_audit
  WHERE organization_id = 'ORG' ORDER BY created_at DESC LIMIT 10;
```

## 3. Test cards

Any future expiry, any CVC, any postal code.

| Card | Behaviour |
|---|---|
| `4242 4242 4242 4242` | succeeds |
| `4000 0000 0000 0341` | attaches, then the renewal charge fails |
| `4000 0000 0000 0259` | succeeds, then a dispute is raised |

## 4. Pro monthly

- [ ] Open `https://app.joobq.io/ui/?signup=1&plan=pro&billing=monthly` in a private window. Sign up with a fresh email
      and organization name, follow the verification mail, sign in.
- [ ] Deployments & licensing shows **Pro** selected and **Monthly · <!--price:pro.monthly-->$149<!--/price--> / month**.
- [ ] Click **Purchase Pro license** and pay with `4242 4242 4242 4242`.
- [ ] The page shows **Paid license active** within a minute.

**Expect (billing query):** `tier = pro`, `state = active`, `max_users = 0`, `max_deployments = 1`,
`extra_deployments = 0`, `sso_allowed = false`, `paid_until` about one month ahead. **Audit:** a
`billing.subscription:sub_...` row, outcome `active`. **Stripe webhooks:** the events show `200`.

## 5. Pro yearly

- [ ] Repeat section 4 with a **new** organization (one organization cannot hold two subscriptions) and
      `https://app.joobq.io/ui/?signup=1&plan=pro&billing=yearly`. Expect **Yearly · <!--price:pro.yearly-->$1,490<!--/price--> / year** preselected.

**Expect:** the same results, with `paid_until` about one year ahead.

## 6. One extra deployment (use the monthly organization from section 4, `ORG`)

- [ ] **Before the grant, a second server is refused.** Make two enrollment tokens (Deployments & licensing >
      Enrollment tokens) restricted to `https://one.example.com` and `https://two.example.com`, and start a JoobQUI
      server for each with `JOOBQUI_ENROLLMENT_TOKEN` (see `docs/how-to/get-a-licence-and-connect.md`). The first
      connects; the second fails with `deployment_limit_reached` (HTTP 409).
- [ ] **Add the add-on in Stripe.** Customers > the customer > its subscription > Update subscription > Add product:
      *JoobQ Pro: extra deployment*, the **monthly** price, quantity `1` (a yearly subscription takes the
      yearly add-on price).
- [ ] After the webhook, the page still shows **Paid license active** and `tier` is still `pro`. If it turns unpaid,
      the `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_*_PRICE` variable is missing or the interval differs.
- [ ] **Grant the slot** in the Render Shell:

  ```bash
  joobqui-control-plane platform:extra-deployments ORG 1
  ```

  Expect `{"organization_id":"ORG","extra_deployments":1,"max_deployments":2}`.
- [ ] The second server connects now. A third server at a new address is refused with `deployment_limit_reached`.
- [ ] No cap: `platform:extra-deployments ORG 4` is accepted (`extra_deployments` becomes `4`); set it back to `1`. Only an N
  above 100 is refused (`invalid_extra_deployments`).

**Expect (billing query):** `max_deployments = 2`, `extra_deployments = 1`. **Audit:** a `platform.extra_deployments`
row, outcome `0->1`. Trigger one more Stripe event (change the item quantity and back): `max_deployments` stays `2`.

To remove the grant: `platform:extra-deployments ORG 0`. Only Pro takes extras.

## 7. Rules to spot-check (optional, about 30 minutes)

Use the section 4 organization, on a **test clock** where noted. Run the billing query after each step.

| Step | Expect |
|---|---|
| Cancel the subscription at period end | `state` stays `active` until `paid_until`, then the licence ends |
| Refund the last payment (Payments > Refund) | access ends at once (`charge.refunded`) |
| Card `4000 0000 0000 0259`, then the dispute | access ends at once (`charge.dispute.created`) |
| Test clock: advance past the period end with card `4000 0000 0000 0341` | active for 7 days from the period start, then `unverified`; a connected server keeps checking in meanwhile |
| Test clock: advance a paid yearly subscription past its period end | the renewal is paid, `paid_until` moves a year on |

## 8. Record the result

| Section | Pass / fail | Billing query output | Webhook delivery status |
|---|---|---|---|
| 4 Pro monthly | | | |
| 5 Pro yearly | | | |
| 6 Extra deployment | | | |
| 7 Rules (optional) | | | |

Attach any failing Render log lines (they never contain keys), then post the table on issue #65. All of sections 4 to 6
passing is what closes it.

## If something fails

| Symptom | Check |
|---|---|
| Purchase does not activate | Stripe > Webhooks > deliveries. `400 invalid_stripe_signature` means the wrong `whsec_` secret. Then the Render log for `billing_reconcile_unavailable` |
| `serve` does not start after the change | The message names the variable: a mode mismatch between key and `LIVE_MODE`, a duplicated price id, or an add-on price without its Pro price |
| Add-on turns the licence unpaid (section 6) | Missing add-on price variable or mixed intervals; the code is `StripeGateway#licensed_item` |
| Second server still refused after the grant (section 6) | `Ledger#platform_set_extra_deployments`; check the audit row and `max_deployments` |

## Going live later

Repeat section 1 in live mode, replace all five price ids and both secrets with live ones, set
`JOOBQUI_STRIPE_LIVE_MODE=true`, remove the test organizations (their `cus_` ids do not exist in live mode), make one
real purchase and refund it. Details: `OPERATIONS.md`, "Going live". Then set `JOOBQUI_SIGNUP_POLICY=open` in
`render.yaml` if it is not already.
