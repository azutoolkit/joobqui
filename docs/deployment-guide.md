# Deploy JoobQUI

This is the installation guide for the **SaaS control plane you operate**.
Customers sign in to this console to manage their organizations and environments.
They continue to operate their own Redis and workers. An optional **paid
self-hosted console** is a separate deployment and uses the same SaaS identity.

The SaaS deployment consists of one application image, PostgreSQL, and optionally
Caddy for HTTPS. It needs no Node server, application data disk, customer Redis,
or worker process. PostgreSQL and Caddy have persistent Docker volumes.

## Before the first release

At the merge check for this guide, `master` was `caf032d` (PR #21). PR #22 was
merged as `28ecb28` **into `feature/azu-branded-shell-dashboard`**, after PR #21
had already merged. Consequently its live-workflow/recovery changes had not
reached `master`. The branch containing this guide brings that reviewed merge
forward. Merge this follow-up into `master` before tagging the combined release.

The release maintainer should then:

1. Wait for the merged commit's required CI checks to pass. A local test result
   does not establish that the GitHub run passed.
2. Configure repository Actions secret `JOOBQ_PRO_TOKEN` with read access to the
   private SDK dependency. This is a **build** credential, never a runtime secret.
3. Generate and retain the vendor signing key described under [billing](#enable-paid-self-hosted-licensing).
   Set repository Actions variable `JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64` to its
   **public** trust ring. Tagged CI builds both SaaS and licensed self-hosted
   images and refuses missing trust or the committed test signer.
4. Create an unused release tag on the reviewed `master` commit. Replace
   `vX.Y.Z` below with the chosen semantic version; it is not an existing image.

```sh
git fetch origin master --tags
git switch master
git pull --ff-only origin master
git tag -a vX.Y.Z -m 'JoobQUI vX.Y.Z'
git push origin vX.Y.Z
```

The `Control plane` workflow validates the stack and publishes:

- `ghcr.io/azutoolkit/joobqui:vX.Y.Z` — SaaS control plane.
- `ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z` — paid self-hosted console.

Verify the workflow and both registry artifacts before announcing the release.
Keep the tag and resolved image digest in the deployment record. No `latest`
image or publicly published release is assumed by this guide. Current CI builds
on Linux amd64; do not assume an ARM64 image is available.

## Hosting recommendation

For a small initial fleet, the lowest-cost practical reference setup is a
**Hetzner Cloud Linux x86 VM with 4 GiB RAM**, using this Compose deployment and
an off-host backup destination. Choose an Intel/AMD instance; the release pipeline
does not currently publish ARM images. Pick the region closest to most customers'
Redis endpoints, and retain a stable outbound IP for customer ACL allowlists.

This keeps the service count and bill small: one VM, PostgreSQL on its persistent
volume, static UI/API, and Caddy. Budget for the VM, public IPv4 where charged,
backup storage and any provider backup feature. Compare the current checkout
price for your region, taxes and billing period; this guide does not assume a
fixed monthly price. Avoid Kubernetes or a separate Node hosting service for V1.

The remaining owner work is host security updates, disk/capacity monitoring,
PostgreSQL maintenance, automated database backups and restore drills. Provider
VM snapshots can help restore the host but do not replace verified PostgreSQL
backups or the separately retained encryption keys. The one-host reference has
an outage during host failure or maintenance; it is not a high-availability design.

If minimizing administrator time matters more than the smallest bill, consider
**DigitalOcean App Platform with Managed PostgreSQL**. Deploy the same application
image, use the platform HTTPS/secret facilities, and retain the key ring in your
secret manager. This costs more but transfers host patching and much database
maintenance to the provider. Confirm current backup retention, restore options,
connection limits, supported architecture, egress pricing and outbound-IP options.

A managed platform does not use the bundled Compose PostgreSQL/Caddy services.
Use its direct PostgreSQL connection endpoint with provider-supported TLS and
explicit migration release commands. Avoid transaction-pooling endpoints where
session advisory locks cannot be preserved. Database connection budgets still
apply. Restore tests and protection of application encryption keys remain yours.

## Host requirements

Use a Linux amd64 host with Docker Engine, Docker Compose v2 supporting `--wait`,
Git, Python 3 and OpenSSL. A small initial installation can start with 2 vCPU and
4 GiB RAM; size PostgreSQL storage, connections and retention for the actual load.
Operators pulling images do not need Crystal, Node, or private shard credentials.

Create a DNS record such as `console.example.com` pointing at the host. Allow
inbound TCP 80/443 for HTTPS and certificate renewal, and administrative SSH as
appropriate. The application port binds to loopback; PostgreSQL is not published.
Allow outbound access to the image registry, certificate authorities, public DNS,
and customer-approved public TLS Redis destinations. Billing additionally needs
Stripe HTTPS access. Keep the host clock synchronized.

If GHCR is private, authenticate with an identity granted package read access:
`docker login ghcr.io`. Enter credentials interactively or through your secret
manager's stdin integration, never as command-line arguments.

## Install the SaaS control plane

Run these commands in a **new deployment directory**. Obtain the repository or
release bundle for the same tag as the application image. A private repository
requires repository read access in addition to package read access.

```sh
git clone --branch vX.Y.Z --depth 1 https://github.com/azutoolkit/joobqui.git
cd joobqui
umask 077
cp .env.example .env
python3 scripts/init-secrets.py
```

Edit `.env` to select your published release and DNS name:

```dotenv
JOOBQUI_IMAGE=ghcr.io/azutoolkit/joobqui:vX.Y.Z
JOOBQUI_DOMAIN=console.example.com
JOOBQUI_PORT=4000
```

The remaining connection-budget defaults can stay unchanged initially. The
secret generator creates these files once and never replaces an existing key:

| File | Purpose |
| --- | --- |
| `secrets/postgres_password` | PostgreSQL administrator for this Compose project |
| `secrets/database_url` | Application connection to the `postgres` service |
| `secrets/encryption_keys` | Versioned encryption key ring for customer credentials |
| `secrets/metrics_token` | Authorization for `/metrics` |

The parent directory stays `0700`; individual files are `0444` so the non-root
container can read Compose bind-mounted secrets. Do not widen the directory's
permissions. Use a secret manager for production retention and recovery.
`init-secrets.py` does not change an existing PostgreSQL user's password.

Validate configuration, pull images, and migrate before starting the application:

```sh
docker compose config --quiet
docker compose pull postgres app migrate
docker compose up -d --wait postgres
docker compose run --rm --no-deps migrate
```

Schema changes use native CQL migrations. Existing application history is adopted
without replay; the old ledger remains for compatible-image rollback. See the
[CQL migration guide](migrations.md).

A migration error stops this procedure. Resolve it before starting application
replicas. Migration execution is advisory-locked and safe to repeat.

### Create the first organization and administrator

Choose a password in your password manager and write it without placing it in
shell history or command arguments:

```sh
python3 - <<'PY'
import getpass
from pathlib import Path
password = getpass.getpass('Initial administrator password (12–72 bytes): ')
if not 12 <= len(password.encode()) <= 72:
    raise SystemExit('Password must be 12–72 bytes')
p = Path('secrets/bootstrap_password')
with p.open('x') as f:
    f.write(password + '\n')
p.chmod(0o444)
PY

docker compose run --rm --no-deps \
  -e JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/bootstrap_password \
  -v "$PWD/secrets/bootstrap_password:/run/bootstrap_password:ro" \
  app bootstrap acme 'Acme' admin@example.com admin
```

Record the returned organization UUID and account ID. Remove the temporary
password file **after successful bootstrap**:

```sh
rm secrets/bootstrap_password
```

Bootstrap creates an explicit organization membership. It never derives tenancy
from email domains. Repeating the same mapping is safe; it cannot add a different
administrator to an existing organization. Existing accounts retain their password.

### Start the application and HTTPS

The database and migration step have already completed, so start only these
services; do not build application images on the production host:

```sh
docker compose up -d --no-build --no-deps --wait app
docker compose --profile https up -d --no-build --no-deps caddy
docker compose exec -T app joobqui version
docker compose exec -T app joobqui doctor
curl --fail http://127.0.0.1:4000/health/ready
curl --fail https://console.example.com/health/ready
```

Caddy obtains and renews certificates when DNS and ports are reachable. Persist
its named volumes. If you already operate a TLS proxy, omit the Caddy profile and
proxy to loopback port 4000; preserve the HTTPS origin and redact authentication
callback query strings from access logs. Normal browser login requires HTTPS
because session cookies are Secure/HttpOnly.

Open **`https://console.example.com/ui/`** and sign in with the administrator
email/password. Use the organization UUID if you need to select its initial
membership. Check `/ui/workflows` directly to verify nested SPA routing.

The default Compose project runs no customer Redis or worker. Never enable the
`dev` or smoke-test overlays on this production installation.

## Onboard customer organizations and environments

The deployment operator creates each new organization's first account/membership
with `bootstrap`, using a different organization slug and a fresh temporary
password file. Reuse the exact email when an existing account should join another
organization. The same SaaS account can hold separate roles in several
organizations. V1 has no automatic organization provisioning by email domain.

Organization administrators can manage existing accounts through **Access**.
For a new account, the deployment operator can use `member-add` with a temporary
`JOOBQUI_BOOTSTRAP_PASSWORD_FILE`; see [account operations](paid-self-hosted.md#accounts-and-membership).

For each customer's environment:

1. Have the customer run their JoobQ workers and a standalone public TLS Redis
   endpoint with ACL credentials. Private networking, Cluster and Sentinel are
   outside this SaaS connection contract.
2. As an organization admin, open **Connect environment**, enter its `rediss://`
   connection details, and probe before saving. The service verifies destinations,
   TLS and ACL connectivity; failed probes do not persist their credentials.
3. Review the observed durability assessment and timestamp. Redis outages affect
   that environment, not application readiness. An unverified assessment is not
   evidence of durable persistence.
4. Publish the customer-side job registry/catalog for submission and operational
   discovery. Publish workflow observations to enable live dependency graphs;
   without them the graph reports missing publication explicitly.
5. Test viewer/operator/admin boundaries with separate memberships before inviting
   more operators. Automation tokens are shown once; retain them in a secret manager.

Publication helpers, exact ACL requirements, live graph bounds and compatibility
limits are documented in [tenant operations](tenant-operations.md). Installing
JoobQUI does not deploy these hooks to remote workers or host their code.

## Enable paid self-hosted licensing

This is required **before selling or activating self-hosted access**. Monitoring
can operate without Stripe, but missing billing configuration never grants a free
license. Local self-hosted passwords and legacy tokens do not authorize access.

Generate the vendor signing key on a controlled machine before building the
release's self-hosted image:

```sh
umask 077
python3 scripts/init-license-signing.py --key-id license-v1 \
  > secrets/license-signing-metadata.json
```

Keep `secrets/license_signing_key` private and backed up. The generated public
ring and metadata's `PUBLIC_BUILD_ARGUMENT` are safe public trust material. Put
that public base64 value into Actions variable
`JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64` **before tagging**. Do not use the committed
test key. The matching private key is mounted only into the SaaS runtime.

In Stripe, create a positive-price recurring self-hosted product and register:

`https://console.example.com/billing/stripe/webhook`

Use the event list in the [billing setup](paid-self-hosted.md#saas-operator-setup).
Store API/webhook secrets through your secret manager in
`secrets/stripe_secret_key` and `secrets/stripe_webhook_secret`, inside the private
secrets directory and readable by the container. Configure nonsecret `.env` values:

```dotenv
JOOBQUI_PUBLIC_ORIGIN=https://console.example.com
JOOBQUI_STRIPE_SELF_HOSTED_PRICE=price_YOUR_RECURRING_PRICE
JOOBQUI_STRIPE_LIVE_MODE=true
JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS=1
JOOBQUI_LICENSE_SIGNING_KEY_ID=license-v1
JOOBQUI_LICENSE_SIGNING_KEY_PATH=./secrets/license_signing_key
```

Use the billing overlay for **every subsequent application configuration command**:

```sh
docker compose -f compose.yml -f deploy/compose.billing.yml config --quiet
docker compose -f compose.yml -f deploy/compose.billing.yml run --rm --no-deps migrate
docker compose -f compose.yml -f deploy/compose.billing.yml \
  up -d --no-build --no-deps --force-recreate --wait app
docker compose -f compose.yml -f deploy/compose.billing.yml exec -T app joobqui doctor
```

First exercise real Stripe test checkout, paid invoice, renewal, cancellation,
payment failure and webhook redelivery in a **separate staging deployment** using
test keys/price and `JOOBQUI_STRIPE_LIVE_MODE=false`. A test-mode proof does not
activate a live-mode self-hosted image; that end-to-end staging deployment needs
an explicitly built test-mode image, kept out of production distribution. See
[licensing validation](paid-self-hosted.md#validation-boundary). Automated fixtures
do not establish real Stripe checkout success. After live activation, verify one
paid pilot organization's deployment registration, sign-in and revocation.

Customers deploy the separate licensed image using
`deploy/selfhosted.compose.yml`, their deployment ID/one-time secret, their own
Redis and a separate local PostgreSQL database. Follow the
[paid self-hosted installation](paid-self-hosted.md#customer-purchase-and-deployment-activation). The SaaS
signing private key and Stripe secrets never go to customer installations.
If both consoles use the same host, use one shared TLS proxy; two Caddy instances
cannot both bind host ports 80/443.

## Daily operations

```sh
docker compose ps
docker compose logs --tail=100 app
docker compose logs --tail=100 caddy
docker compose exec -T app joobqui doctor
curl --fail http://127.0.0.1:4000/health/live
curl --fail http://127.0.0.1:4000/health/ready
```

For billing-enabled deployments, add `-f compose.yml -f deploy/compose.billing.yml`
to application commands. Logs omit request bodies and credential-bearing URLs.
Avoid driver/debug logs and proxy callback logging that expose secrets.

`/health/live` measures process responsiveness. `/health/ready` requires the
current schema and PostgreSQL, not customer Redis. Scrape protected `/metrics`
using `secrets/metrics_token` as a bearer token from a secret file; it is separate
from user authentication. Monitor PostgreSQL storage/connections, partial fleet
failures, observation age, Redis pool pressure and probe failures.

Defaults per instance: PostgreSQL pool 20; Redis four connections per environment,
128 total, 32 cached pools, eight waiters, one-second checkout, five-minute idle
pool eviction; fleet polling concurrency eight. More replicas multiply connection
budgets. Reserve PostgreSQL capacity for migrations and administrative commands.
The reference Compose file is a single application replica; its fixed published
port is not a multi-replica load balancer. Use separate upstream replicas behind
your proxy when scaling, with the same database and encryption ring.

## Backups

Run regular backups and copy them encrypted to off-host storage. Example database
backup, run from the deployment directory:

```sh
umask 077
mkdir -p backups
chmod 0700 backups
joobqui_backup="backups/control-$(date -u +%Y%m%dT%H%M%SZ).dump"
docker compose exec -T postgres pg_dump -U joobqui -d joobqui -Fc > "$joobqui_backup"
docker compose exec -T postgres pg_restore --list < "$joobqui_backup" > /dev/null
```

A listing check is not a restore exercise. Regularly restore into an isolated
installation and verify that known sealed credentials decrypt. Independently
retain the **entire encryption key ring**, PostgreSQL credentials, deployment
configuration and exact image digest in a secret manager. If billing is enabled,
retain the vendor signing private key and Stripe configuration too. A PostgreSQL
backup without its encryption keys cannot recover customer connection settings.
Caddy volumes retain certificate/account state; customer Redis persistence and
worker recovery remain the customer's responsibility.

## Upgrade and roll back

Keep the previous image digest and a verified backup before upgrading. Check out
configuration/scripts for the new release and change only `JOOBQUI_IMAGE` in
`.env` to the new immutable tag/digest; preserve `.env` and `secrets/`. Do not rerun
`cp .env.example .env` over an existing installation. Avoid an exported shell
`JOOBQUI_IMAGE` overriding the value you just edited in `.env`.

```sh
docker compose config --quiet
docker compose pull app migrate
docker compose run --rm --no-deps migrate
docker compose up -d --no-build --no-deps --wait app
docker compose exec -T app joobqui doctor
curl --fail http://127.0.0.1:4000/health/ready
```

Use the billing overlay throughout if enabled. Migrate before replacing replicas;
if migration fails, leave the previous application running and investigate.
Schema changes follow expansion compatibility. Never automatically down-migrate.

For application rollback, set `JOOBQUI_IMAGE` back to the retained digest, then
recreate `app` with `up -d --no-build --no-deps --wait app` and run doctor/readiness.
Keep the expanded database schema. A rollback is safe only where the previous
image is compatible with that schema and configuration; rehearse it in staging.

## Restore after a host loss

Use a **replacement installation with a new, empty PostgreSQL volume**, the
matching application version, the original database credentials and retained
key ring. Stop application replicas and public ingress until recovery completes.
Do not restore over the running production database.

```sh
docker compose up -d --wait postgres
docker compose exec -T postgres pg_restore --exit-on-error --no-owner \
  -U joobqui -d joobqui < /secure-backups/control-plane.dump
docker compose run --rm --no-deps migrate
docker compose run --rm --no-deps app doctor
```

Before reopening ingress, verify organization membership and credential decryption
in isolation. For a security-sensitive restore, invalidate restored sessions and
license tokens so users sign in again:

```sh
docker compose run --rm --no-deps app sessions-revoke-all
docker compose up -d --no-build --no-deps --wait app
docker compose --profile https up -d --no-build --no-deps caddy
```

Again, use the billing overlay if enabled. Recheck billing/provider state and
customer environment status before declaring recovery complete. Never replace
lost keys with freshly generated ones and expect old ciphertext to decrypt.

## Rotate credentials and keys

- **Customer Redis credentials:** an organization admin probes and saves the new
  credentials through the environment update flow. Revision checks prevent stale
  overwrites; obsolete pools drain without interrupting unrelated environments.
- **Encryption ring:** add a fresh 32-byte key under a new ID and retain all old
  keys. For multiple replicas, first distribute the new key as non-primary to
  every replica, then promote it to the first slot. Recreate processes after secret
  changes; a file edit alone does not reload configuration. Re-seal environment
  credentials through the authorized update flow. Retain old keys while any live
  ciphertext or retained backup needs them. Never reuse a key ID for new material.
- **Vendor signing key:** distribute a public ring containing old and new public
  keys in self-hosted images before switching the SaaS signing key. Keep the
  private material only in SaaS. Follow [signing-key rotation](paid-self-hosted.md).
- **Metrics/deployment secrets:** rotate the appropriate secret file and recreate
  affected processes/collectors. A lost one-time deployment secret requires
  revoking and registering that deployment again.

## Troubleshooting

| Symptom | First checks |
| --- | --- |
| Image cannot pull | Tag was published successfully; GHCR package permission; Linux architecture |
| Migration/doctor fails | PostgreSQL health/storage, secret mount readability, correct DB URL and key ring |
| HTTPS does not start | DNS, ports 80/443, Caddy logs, conflicting proxy bindings |
| Browser cannot stay signed in | HTTPS origin, active/verified account, membership, expiry/revocation; optional organization UUID |
| Environment probe fails | Public DNS answers, TLS chain/hostname, ACL credentials and command permissions |
| Graph unavailable/stale | Customer publisher installed, pin/sequence compatibility, last publication and ACLs |
| `429` | Shared organization/account budget; honor `Retry-After`; reduce concurrent polling |
| `billing_not_configured` | Billing overlay and complete Stripe/signing configuration |
| `missing_joobqui_saas_issuer` in customer console | Use licensed self-hosted configuration; SaaS issuer/client settings are required |
| `untrusted_license_signer` | Customer image trusts the current vendor public key and correct live/test mode |

The focused runbooks are [control-plane operations](control-plane-operations.md),
[tenant operations](tenant-operations.md), [paid self-hosted licensing](paid-self-hosted.md),
and the [release validation record](release-readiness.md).
