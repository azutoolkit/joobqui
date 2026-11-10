# Go-live checklist

The steps only you can do before launch, in the order to do them. Each ends with a check. Steps marked **(Claude)**
are code changes I make once you hand over what the step produces.

| # | Step | Blocks | Time |
|---|---|---|---|
| 1 | GitHub Actions billing | Every test and the image build | 10 min |
| 2 | Licence signing key (public half) | Any customer server being licensed | 15 min |
| 3 | JoobQ Pro signing key | Pro for every customer | 20 min |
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
3. Check the two repository secrets CI needs: `azutoolkit/joobqui` > **Settings** > **Secrets and variables** >
   **Actions**:
   - `JOOBQ_PRO_TOKEN`: a fine-grained token that can read `azutoolkit/joobq-pro` (Contents: read-only).
   - `JOOBQ_PRO_LICENSE`: a Pro key for the workflow scenarios. This one changes in step 3; leave it for now.
4. Open **Actions**, pick the latest **CI** run on `master` and choose **Re-run all jobs**.

**Check:** the run lasts minutes, not seconds, and its jobs show logs. A red job with logs is progress: send me the
failing job and I fix it.

---

## 2. Licence signing key (public half)

A release image verifies licences only against a key compiled into it. Today none is compiled in, so no customer
server could be licensed. The image build now refuses to finish until one is there.

The key pair is the portal's identity key (`identity-v1`). If you already made it for Render, skip to step 3 of this
section.

1. On a trusted machine, in a checkout of the repository:

   ```bash
   python3 scripts/init-authly-signing.py --directory secrets/authly-app --key-id identity-v1
   ```

   It writes `signing_key.pem` (private), `public_key.pem` and `public_keys.json` in `secrets/authly-app/`, and never
   overwrites an existing key.
2. Back up `signing_key.pem` outside Render and outside the repository. **Losing it invalidates every licence ever
   sold; it cannot be replaced without re-issuing all of them.**
3. Send me the contents of `public_key.pem` (it starts with `-----BEGIN PUBLIC KEY-----`). It is safe to share.
4. **(Claude)** I compile it into `src/services/licensing/trusted_keys.cr` under the id `identity-v1`.

**Check:** after my change, `docker run --rm <image> ./joobqui version` prints `"license_keys":"compiled"`.

---

## 3. JoobQ Pro signing key

The Pro key compiled in today is a throwaway development key, and the portal has no key to sign Pro keys with. Paying
customers would get Core only.

1. On a trusted machine, generate the key pair:

   ```bash
   openssl genpkey -algorithm ed25519 -out pro_signing_key.pem
   ```

2. Print its public value (43 characters, letters, digits, `-` and `_`):

   ```bash
   openssl pkey -in pro_signing_key.pem -pubout -outform DER | tail -c 32 | base64 | tr '+/' '-_' | tr -d '=\n'
   ```

3. Choose an id for the key that is **not** `joobq-pro-2026-11` (that id belongs to the throwaway key), for example
   `joobq-pro-prod-1`.
4. Back up `pro_signing_key.pem` outside Render and outside the repository.
5. Send me the id and the public value from step 2. Both are safe to share.
6. **(Claude)** I replace the throwaway key with yours here (`src/services/licensing/pro_token.cr`) and in
   `azutoolkit/joobq-pro`, release joobq-pro, update this repository to that release, and switch CI's workflow
   scenarios to a key of their own.
7. Keep the file for step 4, where it goes onto Render.

**Check:** after step 4, the portal's **Deployments & licensing** page shows the Pro entitlement as **Active** for a
licensed organization, and a connected server answers `"pro": true` under `features` at `/api/v1/capabilities`.

---

## 4. Render settings

All of this is on the `joobqui-control-plane` service, under **Environment** unless said otherwise. The full
background is in `OPERATIONS.md`, "Deploying to Render".

### 4.1 Keys and secrets

| What | Where | Value |
|---|---|---|
| `authly_signing_key.pem` | Secret Files | `signing_key.pem` from step 2 |
| `authly_public_keys.json` | Secret Files | `public_keys.json` from step 2 |
| `pro_signing_key.pem` | Secret Files | The file from step 3 |
| `JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE` | Environment | `/etc/secrets/pro_signing_key.pem` |
| `JOOBQ_PRO_LICENSE_SIGNING_KID` | Environment | The id you chose in step 3 |
| `JOOBQUI_SECRETS_KEY` | Environment | `openssl rand -hex 32` |
| `JOOBQUI_ENCRYPTION_KEYS` | Environment | `echo "primary:$(openssl rand -base64 32)"` |
| `GITHUB_TOKEN` | Environment | A token that can read `azutoolkit/joobq-pro` (for the build) |

Back up `JOOBQUI_SECRETS_KEY` and `JOOBQUI_ENCRYPTION_KEYS` with the two PEM files. Losing either makes stored
secrets unreadable.

### 4.2 Mail

Set `SMTP_HOST`, `SMTP_USERNAME`, `SMTP_PASSWORD` and `SMTP_FROM` from your mail provider (STARTTLS on port 587).
Sign-up cannot be opened without it: new accounts confirm their address by mail.

### 4.3 The client address header

Until this is set, every visitor shares one rate limit, and anyone can block a server from connecting.

1. Find the header Render's proxy sets to the visitor's address and that a visitor cannot set themselves (look at a
   request's headers in a temporary log).
2. Set `JOOBQUI_CLIENT_IP_HEADER` to its name.

### 4.4 Stripe

Do it in test mode first, then repeat in live mode.

1. In Stripe, create two products with monthly prices and no trial: Starter and Team.
2. Add a webhook endpoint `https://app.joobq.io/billing/stripe/webhook`, API version `2024-06-20`, with the events
   `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`, `invoice.paid`,
   `invoice.payment_failed`, `charge.refunded`, `charge.dispute.created`.
3. Configure the customer portal: cancel at period end only; switching only between Starter and Team; no quantity
   change; links to your terms and privacy pages.
4. Create a restricted key: write on Customers, Checkout Sessions and Customer portal; read on Subscriptions,
   Invoices, Charges and Disputes.
5. On Render set `JOOBQUI_STRIPE_SECRET_KEY`, `JOOBQUI_STRIPE_WEBHOOK_SECRET`, `JOOBQUI_STRIPE_STARTER_PRICE` and
   `JOOBQUI_STRIPE_TEAM_PRICE`.
6. Test in test mode: a purchase with card `4242 4242 4242 4242`, a cancellation, a refund.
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

Needs steps 1, 2 and 3 done and the branch merged to `master`.

1. Tell me to merge. The push to `master` runs CI; its last job builds the self-hosted image and pushes
   `ghcr.io/azutoolkit/joobqui-selfhosted` as `:latest`, `:master` and `:sha-<commit>`.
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

1. **Terms:** replace the text of `website/src/pages/terms.astro` with your reviewed terms and remove the banner that
   says "Draft placeholder, pending legal review".
2. **Privacy:** the same for `website/src/pages/privacy.astro`.
3. **Sales mailbox:** confirm `sales@joobq.io` receives mail. It is the website's contact link and the portal's
   **Contact sales** link (`website/src/data/site.config.ts`).
4. **Pricing claims:** `website/src/data/pricing.ts` has two notes to confirm: what support each tier includes, and
   the Enterprise terms. Tell me the answers and I update the copy.
5. Send me the final text for 1 and 2 if you want me to place it; the content itself is yours and your counsel's.

**Check:** `https://www.joobq.io/terms` and `/privacy` show no draft banner, and a test message to the sales address
arrives.

---

## After launch

- Publish the SDK packages only after one green CI run that includes the SDK conformance job. The .NET SDK change has
  not been compiled anywhere yet.
- Scrape the portal's `/metrics` with the token Render generated (`JOOBQUI_METRICS_TOKEN`).
- Make one real purchase and refund it.
