# Go-live checklist

The steps only you can do before launch, in the order to do them. Each ends with a check. Steps marked **(Claude)**
are code changes I make once you hand over what the step produces.

| # | Step | Blocks | Time |
|---|---|---|---|
| 1 | GitHub Actions billing | Every test and the image build | 10 min |
| 2 | Licence signing key (public half) | Any customer server being licensed | 15 min |
| 3 | JoobQ Pro signing key | The portal starting on a live Stripe key; Pro on servers built before 0.9.0 | 20 min |
| 4 | Render settings | The portal taking sign-ups and money | 1 to 2 h |
| 5 | Publish the image | Customers pulling the server | 30 min |
| 6 | Legal pages and contact | A public launch | Yours to judge |

Private keys never go into chat, a commit, or an issue. Only the **public** values named below come back to me.

---

## 1. GitHub Actions billing

Every run on `master` has failed within seconds, with no logs, since 6 November. Nothing has been tested or built by
CI since.

1. Open GitHub > your profile picture > **Organizations** > `azutoolkit` > **Settings** > **Billing and licensing**.
2. Look for a failed payment or a spending limit of $0 on Actions. Fix the payment method, or raise the Actions
   budget (the repository is private, so its runs use paid minutes).
3. Delete the two repository secrets CI no longer uses: `azutoolkit/joobqui` > **Settings** > **Secrets and
   variables** > **Actions**:
   - `JOOBQ_PRO_TOKEN`: every shard is public, so the build reads no private repository.
   - `JOOBQ_PRO_LICENSE`: JoobQ Pro needs no key.
4. Open **Actions**, pick the latest **CI** run on `master` and choose **Re-run all jobs**.

**Check:** the run lasts minutes, not seconds, and its jobs show logs. A red job with logs is progress: send me the
failing job and I fix it.

---

## 2. Licence signing key: done

The public half of the new key (`identity-v2`, RSA 3072 bits) is compiled into the self-hosted server
(`src/services/licensing/trusted_keys.cr`), and `render.yaml` names `identity-v2` as the id the portal signs with. The
key it replaces (`identity-v1`) is trusted nowhere any more.

This is merged to `master` (`0f60dc3`) and the portal on Render runs on the new key: `JOOBQUI_AUTH_KEY_ID` is
`identity-v2` and `joobqui-control-plane doctor` reports `"identity":"configured"`. Issue 57 is closed.

Consequences of the switch: everyone signed in to the portal was signed out, and a server connected under the old key
must be connected again. Back up `secrets/authly-v2/signing_key.pem` outside Render and the repository.

**Check:** `docker run --rm <image> ./joobqui version` prints `"license_keys":"compiled"`.

---

## 3. JoobQ Pro signing key: merged, two follow-ups

From 0.9.0 JoobQ Pro is part of the `joobq` shard and checks no key. The portal still signs a Pro key at each licence
check-in, for servers and workers built before 0.9.0, and with a live Stripe key it refuses to start without a usable
signing key, so this step stays.

The public half of the new key (`joobq-pro-prod-1`) is compiled in here (`src/services/licensing/pro_token.cr`) and in
`azutoolkit/joobq-pro` (the shard of builds before 0.9.0); the development key (`joobq-pro-2026-11`) is gone from both. `render.yaml` points the portal
at `/etc/secrets/pro_signing_key.pem` under that id. This is merged to `master` (`0f60dc3`) and issue 58 is closed;
what is left:

1. Upload `secrets/pro_signing_key.pem` to Render as a Secret File named `pro_signing_key.pem` (step 4.1), if not
   done yet, and confirm after a deploy that the portal's log does not say that Pro tokens will not be issued
   (`doctor` does not check this file).
2. Delete the repository secrets `JOOBQ_PRO_LICENSE` and `JOOBQ_PRO_TOKEN` (step 1.3). `joobq-pro` is no longer a
   dependency of this repository, so there is nothing to release there.

**Check:** after step 4, the portal's **Deployments & licensing** page shows the Pro entitlement as **Active** for a
licensed organization. (A 0.9.0 server answers `"pro": true` under `features` at `/api/v1/capabilities` with or
without a key, so that answer checks nothing.)

---

## 4. Render settings

All of this is on the `joobqui-control-plane` service, under **Environment** unless said otherwise. The full
background is in `OPERATIONS.md`, "Deploying to Render".

### 4.1 Keys and secrets

| What | Where | Value |
|---|---|---|
| `authly_signing_key.pem` | Secret Files | `secrets/authly-v2/signing_key.pem` (replaces the old file) |
| `authly_public_keys.json` | Secret Files | `secrets/authly-v2/public_keys.json` (replaces the old file) |
| `pro_signing_key.pem` | Secret Files | `secrets/pro_signing_key.pem` |
| `JOOBQUI_AUTH_KEY_ID` | Environment | `identity-v2`, only if you set it by hand: `render.yaml` sets it on merge |
| `JOOBQUI_SECRETS_KEY` | Environment | `openssl rand -hex 32` |
| `JOOBQUI_ENCRYPTION_KEYS` | Environment | `echo "primary:$(openssl rand -base64 32)"` |

Back up `JOOBQUI_SECRETS_KEY` and `JOOBQUI_ENCRYPTION_KEYS` with the two PEM files. Losing either makes stored
secrets unreadable.

### 4.2 Mail

Set `SMTP_HOST`, `SMTP_USERNAME`, `SMTP_PASSWORD` and `SMTP_FROM` from your mail provider (STARTTLS on port 587).
Sign-up cannot be opened without it: new accounts confirm their address by mail.

Also set `JOOBQUI_MAIL_POSTAL_ADDRESS` to the postal address the website prints (one line): every Portal mail names it in
its footer. The trial-ending and trial-ended notices point to the plans, and any later marketing mail must carry a postal
address; left empty, the footer has no address line.

### 4.3 The client address header: done

`JOOBQUI_CLIENT_IP_HEADER` is `CF-Connecting-IP` on Render, proven with `script/probe-client-address` on
10 November: Render's edge refuses (403) a request that carries its own `CF-Connecting-IP`, and the eleventh ordinary
request in a minute got `429`, so the portal sees each visitor's real address. `X-Forwarded-For` is not used here: Render
appends to what a visitor sends, so only the right-most entry is Render's (`JOOBQUI_TRUSTED_PROXIES`, default 1), and
`CF-Connecting-IP` is a single address Render sets. Run the probe again if Render changes its proxy.

### 4.4 Stripe

Do it in test mode first, then repeat in live mode.

1. In Stripe, create the prices, with no trial: Pro monthly (<!--price:pro.monthly-->$149<!--/price-->) and yearly (<!--price:pro.yearly-->$1,490<!--/price-->), Enterprise yearly (<!--price:enterprise.yearly-->$9,000<!--/price-->), and
   the extra Pro deployment add-on (<!--price:pro.extraMonthly-->$75<!--/price--> monthly and <!--price:pro.extraYearly-->$750<!--/price--> yearly). Their lookup keys are `pro_monthly`,
   `pro_yearly`, `enterprise_yearly`, `pro_extra_deployment_monthly` and `pro_extra_deployment_yearly`.
2. Add a webhook endpoint `https://app.joobq.io/billing/stripe/webhook`, API version `2024-06-20`, with the events
   `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`, `invoice.paid`,
   `invoice.payment_failed`, `charge.refunded`, `charge.dispute.created`, and `checkout.session.completed` (it records the
   Terms acceptance; OPERATIONS.md, "Terms acceptance").
3. Configure the customer portal: cancel at period end only; switching only between Pro monthly and Pro yearly; no
   quantity change; links to your terms and privacy pages.
4. Create a restricted key: write on Customers, Checkout Sessions and Customer portal; read on Subscriptions,
   Invoices, Charges and Disputes.
5. On Render set `JOOBQUI_STRIPE_SECRET_KEY`, `JOOBQUI_STRIPE_WEBHOOK_SECRET`, `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`,
   `JOOBQUI_STRIPE_PRO_YEARLY_PRICE`, `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE` and the two
   `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_*_PRICE` variables.
6. Test in test mode: a Pro monthly and a Pro yearly purchase with card `4242 4242 4242 4242`, a cancellation, a
   refund, and one extra deployment (the add-on item on the subscription, then `platform:extra-deployments`) after
   which the organization registers a second server.
7. **Test a renewal with a Stripe test clock:** advance a subscription past its period end and confirm a connected
   server still checks in before the invoice is paid. This is the one proof of the renewal fix that does not rest on
   reading Stripe's documentation.
8. **Go live:** repeat steps 1 to 4 in live mode, replace the four values with the live ones, and set
   `JOOBQUI_STRIPE_LIVE_MODE=true`.

**Before step 8, clear the test data.** An organization that bought in test mode cannot buy in live mode: its test
customer id does not exist there. Start live on a database with no test purchases, or delete those organizations.

### 4.5 Open sign-up

Last, once mail and Stripe work: set `JOOBQUI_SIGNUP_POLICY=open` in `render.yaml` (a commit, since the Blueprint
owns that value).

**Check for all of step 4**, in the service's Shell:

```bash
joobqui-control-plane doctor
```

prints `"identity":"configured"`, `"billing":"live"` and `"signup":"open"`. Then
`curl https://app.joobq.io/health/ready` answers `{"status":"ready"}`, and you can sign up, verify the mail, and buy.

---

## 5. Publish the image

Needs step 1 done. The branch is merged to `master` (`0f60dc3`).

1. Re-run CI on `master` (step 1). Its last job builds the self-hosted image and pushes
   `ghcr.io/azutoolkit/joobqui-selfhosted` as `:latest`, `:master` and `:sha-<commit>`. The image build has not run
   anywhere yet: send me the job if it fails.
2. Make the package public (a new package starts private): GitHub > `azutoolkit` > **Packages** >
   `joobqui-selfhosted` > **Package settings** > **Change visibility** > **Public**.
3. Tag the release, which publishes `:v0.1.0`:

   ```bash
   git checkout master
   ```

   ```bash
   git pull
   ```

   ```bash
   git tag v0.1.0
   ```

   ```bash
   git push origin v0.1.0
   ```

4. **(Claude)** I replace `:vX.Y.Z` in the docs with the real tag.

**Check**, from a machine that is not signed in to GitHub's registry:

```bash
docker run --rm ghcr.io/azutoolkit/joobqui-selfhosted:v0.1.0 ./joobqui version
```

prints `"license_keys":"compiled"`. Then run the [Quickstart](../site/quickstart.md) end to end against the real
portal: start the server, **Sign in with JoobQ**, approve the code, and confirm `./joobqui license:status` exits with
status 0. This is the test that would have caught the missing licence key, and nothing in CI does it.

---

## 6. Legal pages and contact

Stripe Checkout and the customer portal link to these pages, so they are part of taking money.

1. **Legal pages:** the Terms, Privacy Policy and the other policies are Markdown in `website/src/legal/*.md`, with the
   company facts in `website/src/legal/legal-config.mjs`. Fill every `[PLACEHOLDER: ...]` (`website/LEGAL_REVIEW.md`
   lists them), have counsel review the text, then set `reviewed: true` in `legalConfig`. Until then the pages show a
   draft banner, are `noindex` and stay out of the sitemap; `pnpm check:legal` enforces this.
2. **Sales mailbox:** confirm `sales@joobq.io` receives mail. It is the website's contact link and the portal's
   **Contact sales** link (`website/src/data/site.config.ts`).
3. **Pricing claims:** `website/src/data/pricing.ts` has two notes to confirm: what support each tier includes, and
   the Enterprise terms. Tell me the answers and I update the copy.
The legal text itself is yours and your counsel's to approve.

**Check:** `https://www.joobq.io/terms` and `/privacy` show no draft banner, and a test message to the sales address
arrives.

---

## After launch

- Publish the SDK packages only after one green CI run that includes the SDK conformance job. The .NET SDK change has
  not been compiled anywhere yet.
- Scrape the portal's `/metrics` with the token Render generated (`JOOBQUI_METRICS_TOKEN`).
- Make one real purchase and refund it.
