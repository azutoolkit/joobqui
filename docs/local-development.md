# Run JoobQUI locally

Use the **SaaS control plane** for the new tenant console. It needs PostgreSQL,
not a local customer Redis or a self-hosted SaaS issuer. `script/dev` starts
`src/control.cr`; `script/dev-selfhosted` starts the separate licensed engine UI.

## UI-only preview with hot reload

Use Node 22.22+ and the pinned pnpm version:

```sh
cd frontend
corepack enable
pnpm install --frozen-lockfile
NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ pnpm dev --host localhost --port 3000
```

Open **http://localhost:3000/?demo=1**. Demo data is visibly marked; mutations are
disabled. This mode needs neither PostgreSQL nor Redis.

## Native SaaS API and live UI

Requirements: Crystal **1.22.2+** (see `.tool-versions`), Shards, Python 3,
PostgreSQL, Node 22.22+ and pnpm 10.28.0. Source dependency installation
needs GitHub read access to `azutoolkit/joobq-pro`. A Docker build-token file does
not automatically configure native Git/Shards authentication.

On macOS with Homebrew, for example:

```sh
brew update
brew install crystal postgresql@17 python
# If Crystal is already installed at 1.22.1, upgrade it:
brew upgrade crystal
brew services start postgresql@17
export PATH="$(brew --prefix postgresql@17)/bin:$PATH"
crystal --version
createdb joobqui_control_dev
```

If the database already exists, keep it; do not drop it to rerun these steps.
Use your version manager when you need the exact compiler in `.tool-versions`.
Do not use `--ignore-crystal-version` to run an older compiler.

From the repository root, terminal 1:

```sh
script/dev
```

The launcher installs locked shards, builds **only the control-plane entrypoint**,
runs native CQL migrations, and starts the API at **http://localhost:4000** on
loopback by default. PostgreSQL must already be running and the database must
exist. It starts no worker and no Redis service. Local encryption/metrics secrets
are generated once under ignored `tmp/control-plane-dev/`; retain that directory
while using its database. Compose production secrets are left untouched.

Override `DATABASE_URL` or `DATABASE_URL_FILE` if using a different local database.
Explicit encryption/metrics direct or `_FILE` settings also take precedence.
The launcher does not load `.env` as shell code. An exported production database
URL would still select that database: check your development environment first.

In terminal 2, inspect configuration or bootstrap an organization:

```sh
script/dev doctor
```

Create a temporary password file without putting its value in shell history:

```sh
python3 - <<'PYTHON'
from pathlib import Path
import getpass, os
os.umask(0o077)
password=getpass.getpass('Initial admin password (12–72 bytes): ')
if not 12 <= len(password.encode()) <= 72:
    raise SystemExit('Password must be 12–72 bytes')
with Path('tmp/control-plane-dev/bootstrap_password').open('x') as out:
    out.write(password+'\n')
PYTHON
JOOBQUI_BOOTSTRAP_PASSWORD_FILE="$PWD/tmp/control-plane-dev/bootstrap_password" \
  script/dev bootstrap acme 'Acme' admin@example.com admin
```

Record the returned organization UUID/account ID. After successful bootstrap:

```sh
rm tmp/control-plane-dev/bootstrap_password
```

Existing accounts retain their password; memberships are explicit. The parent
folder was created by the initial `script/dev` run and remains private.

Then start the live UI, also from terminal 2:

```sh
cd frontend
corepack enable
pnpm install --frozen-lockfile
NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ pnpm dev --host localhost --port 3000
```

Open **http://localhost:3000/** without `?demo=1`. Nuxt's **development-only**
proxy sends `/v1/` and `/auth/` to `http://127.0.0.1:4000`. Sign in using the
bootstrapped account. Cookies remain Secure/HttpOnly: use a browser that supports
Secure cookies on localhost or configure trusted local HTTPS. Do not disable
cookie security for development. A trusted HTTPS reverse proxy can also forward
to the Nuxt dev server.

For a different API port, set `PORT` on `script/dev` and
`JOOBQUI_DEV_API_UPSTREAM=http://127.0.0.1:YOUR_PORT` on the Nuxt command. This
upstream is server-side configuration, never a browser credential setting.
If native Node prefers IPv6 for localhost while the API binds IPv4, retain the
explicit `127.0.0.1` upstream default.

Frontend edits hot-reload. Restart `script/dev` after API edits; it rebuilds when
source/lockfiles change. Use `script/dev --build` to force a rebuild. Ctrl-C stops
the process in that terminal. `/ui/` on the API itself needs generated static
assets; the separate Nuxt dev server does not require a static build.

```sh
curl --fail http://localhost:4000/health/live
curl --fail http://localhost:4000/health/ready
```

Customer environment onboarding still requires public standalone TLS Redis with
ACL credentials. Private local Redis intentionally does not bypass SaaS
SSRF/TLS policy. Use explicit demo mode for UI work without such an endpoint, or
the isolated TLS integration suite for backend engine fixtures.

## Docker development alternative

Use the [deployment guide](deployment-guide.md#install-the-saas-control-plane)
with a local image tag, `scripts/init-secrets.py`, and `docker compose build`.
Builds need a real `JOOBQUI_BUILD_TOKEN_FILE` path with private-shard read access;
`/absolute/path/to/github-token` is a placeholder, not a file created by Docker.
The Docker image serves the generated SPA and does not hot-reload source edits.
Its `database_url` secret names the Compose `postgres` service and is not a native
host connection URL; do not reuse it unchanged with `script/dev`.

## Licensed self-hosted development

```sh
script/dev-selfhosted
```

This starts the original engine UI and its worker processes. It requires a paid
SaaS deployment registration and the issuer, public origin, organization ID,
client ID and deployment secret settings from the
[licensed installation guide](paid-self-hosted.md). Local passwords and legacy
tokens do not replace shared SaaS login. Missing settings are reported before
building or starting processes. Legacy `accounts:create` tasks use this launcher;
SaaS organizations use `script/dev bootstrap` instead.

For engine/browser regression work without a real provider, `script/e2e` uses a
compile-guarded, test-only licensed harness and disposable Redis/PostgreSQL. The
remote provider is an explicit fixture; no fixture or bypass is shipped in the
production entrypoint. See [real-stack testing](../frontend/docs/e2e.md).

## Common startup errors

| Error | Meaning / action |
| --- | --- |
| `missing_joobqui_saas_issuer` | You started `src/app.cr`, `src/self_hosted.cr`, `bin/joobqui` or the licensed launcher. Use `script/dev` / `src/control.cr` for SaaS. |
| Compiler 1.22.1 | Upgrade to the supported compiler; keep the locked shards. |
| PostgreSQL/database unavailable | Start PostgreSQL, create `joobqui_control_dev`, or provide the correct native connection URL. |
| Shards cannot clone `joobq-pro` | Configure native Git read access; Docker build secrets do not configure host Git. |
| UI says sign in again immediately | Remove `?demo=1` for live mode; check account/membership and Secure-cookie localhost/HTTPS support. |
| Dev API returns HTML instead of JSON | Start Nuxt with `NUXT_CONTROL_PLANE=true`; confirm its API upstream and that the SaaS API is listening. |

Launcher verification: the native control-plane target compiled, migrated a fresh
isolated database, passed doctor/readiness while bound to loopback, and retained
its generated key ring across repeated commands. Nuxt's dev proxy returned the
real API's JSON authentication contracts for `/v1/console/session` and
`/auth/login`; SaaS frontend type checking and shell syntax checks passed. The
licensed launcher refused missing issuer settings before process startup.

See [CQL migrations](migrations.md) for adding versions, importing existing history,
and the distinction between the SaaS and self-hosted migration profiles.
