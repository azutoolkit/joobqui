# Local Development Guide — JoobQUI Control Plane, Self-Hosted & Polyglot Demo

This guide walks through starting and testing the entire **JoobQUI** ecosystem locally:

1. **Control Plane License & Deployment Portal** (`bin/joobqui-control-plane` on `https://localhost:4443/ui/`)
2. **Licensed Self-Hosted Operator Console** (`bin/joobqui-selfhosted` on `https://localhost:4444/ui/`)
3. **Acme Commerce Polyglot Microservices Demo** (`examples/polyglot-demo/` across 9 languages)

---

## 1. Prerequisites & One-Time Setup

Ensure the following tools are installed and running on your machine:

- **Crystal** `>= 1.22.2` (`crystal --version`)
- **PostgreSQL** `14+` running on `localhost:5432` (with permission to create local databases)
- **Redis** (`redis-server` and `redis-cli` on `PATH`)
- **Node.js** `20+` & **pnpm** (`corepack enable`)
- **OpenSSL** & **Python 3** (used by local dev scripts to generate TLS certs and secrets)
- *(Optional for the Polyglot Demo)* the toolchains of the SDK languages you want to see: Python 3 runs the Python worker and the traffic generator, Node the TypeScript worker; Ruby, Go, Rust (`cargo`), Java (`javac`), PHP, .NET and Elixir (1.16 or newer, Hex) each run one worker (a worker whose toolchain is missing only fails in its log in `tmp/polyglot-demo/`)

Install Crystal shards and frontend dependencies once from the repository root:

```bash
# 1. Install Crystal dependencies
shards install

# 2. Install Frontend Nuxt dependencies
(cd frontend && pnpm install --frozen-lockfile)

# 3. Build both product binaries
shards build joobqui-control-plane joobqui-selfhosted
```

---

## 2. Start Control Plane + Licensed Self-Hosted Stack (`./script/dev`)

`./script/dev` (`script/dev-console`) provisions two isolated PostgreSQL databases (`joobqui_local_issuer` and `joobqui_local_selfhost`), generates a local TLS CA (`secrets/local-development/ca.pem`), mints a real `jq_lic_<jwt>.<secret>` Enterprise Smart License Token, saves it in the self-hosted instance's data directory (`tmp/console-dev/selfhosted-data`, with the development-only `setup:import-license` task, as **Sign in with JoobQ** would), and starts:

- **Control Plane License Portal** on `https://localhost:4443/ui/`
- **Licensed Self-Hosted Console** on `https://localhost:4444/ui/`
- **Dedicated Local Redis** on `127.0.0.1:6392`
- **Self-Hosted Queue Worker** (`bin/joobqui-selfhosted --worker`)
- **Self-Hosted Demo Workflow Worker** (`bin/joobqui-selfhosted --demo-worker`)

**Workflows run locally.** The stack makes a JoobQ Pro signing key of its own (`secrets/local-development/pro_signing.pem`);
the local portal signs this deployment's Pro key with it, and the self-hosted processes verify against its public half
(`JOOBQ_PRO_PUBLIC_KEYS`, read by development builds only). The key never leaves the machine and unlocks nothing
elsewhere. A stack built before this needs one `./script/dev --build`.

### Step 2.1 — Launch the Stack

```bash
./script/dev
```

*(Use `./script/dev --build` after modifying Crystal or Vue/TypeScript files to recompile binaries and both Nuxt UI bundles before starting.)*

When ready, the terminal prints:

```text
Control Plane Portal : https://localhost:4443/ui/
Self-Hosted Console  : https://localhost:4444/ui/
Admin Email          : developer@example.test
Password             : <generated-password> (from secrets/local-development/password)
Local CA certificate : secrets/local-development/ca.pem
Both the Control Plane (4443) and Licensed Self-Hosted Console (4444) are ready. Ctrl-C stops the stack.
```

To read the generated password at any time:

```bash
cat secrets/local-development/password
```

*(Optional)* Trust the local development CA in macOS Keychain so your browser shows a green lock on `https://localhost:4443` and `https://localhost:4444`:

```bash
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain secrets/local-development/ca.pem
```

### Step 2.2 — Test the Control Plane Portal (`https://localhost:4443/ui/`)

1. Open **https://localhost:4443/ui/** and sign in with `developer@example.test` and the password from `secrets/local-development/password`.
2. **Customer License & Deployments (`/ui/licensing`)**:
   - View your active **Enterprise** subscription, seat usage, and the registered `https://localhost:4444` deployment (`Local Self-Hosted`).
   - Connect another server with **Sign in with JoobQ**: start a second non-release self-hosted build with an empty `JOOBQUI_DATA_DIR`, `JOOBQUI_PORTAL_URL=https://localhost:4443`, `SSL_CERT_FILE=secrets/local-development/ca.pem`, another `PORT` and `JOOBQUI_LICENSE_PUBLIC_KEYS_FILE=secrets/local-development/authly_public_keys.json`, enter the setup code from its log, choose **Sign in with JoobQ**, and approve the code it shows on the portal's `/ui/connect` page (or create an enrollment token on the licensing page and start the server with `JOOBQUI_ENROLLMENT_TOKEN`, `JOOBQUI_PUBLIC_URL` and its connections in the environment: no wizard). It appears under **Connected self-hosted servers**; **Disable** disconnects it.
3. **Creator Platform Admin (`/ui/platform`)**:
   - Because `developer@example.test` is bootstrapped with `platform_admin = true`, open **Platform Admin** in the left navigation.
   - Inspect all customer organizations, seat limits, and deployment heartbeat telemetry.
   - Use **Override Tier** to switch an organization between `pro` (unlimited seats, 1 deployment, no SSO) and `enterprise` (unlimited seats, 10 deployments, SSO).

### Step 2.3 — Test the Licensed Self-Hosted Console (`https://localhost:4444/ui/`)

1. Open **https://localhost:4444/ui/** and sign in locally with `developer@example.test` and the same password from `secrets/local-development/password`.
2. **Queues, Jobs & Workflows**:
   - Visit **Queues** (`/ui/queues`), **Jobs** (`/ui/jobs`), **Dead Letters** (`/ui/dlq`), and **Workflows** (`/ui/workflows`) to inspect live jobs (`TestJob`, `FailJob`) and workflows (`smoke-test`, `order-fulfilment`, `ledger-close`).
3. **Local Users & API Tokens (`/ui/access`)**:
   - Create or manage local self-hosted accounts and API tokens (enforced against your license tier's `max_users` seat cap).
4. **License Status (`/ui/settings`)**:
   - Open **Settings** to see the **License & Subscription** card displaying your active tier, `active_users / max_users` seat meter, SSO entitlement, and token source (`redis`).

### Step 2.4 — Test the Self-Hosted CLI (`./bin/joobqui-selfhosted`)

In a second terminal, export the local self-hosted environment variables and run the CLI commands:

```bash
export DATABASE_URL="postgres://localhost:5432/joobqui_local_selfhost"
export SESSION_SECRET="$(cat secrets/local-development/session_secret)"
export REDIS_HOST="127.0.0.1"
export REDIS_PORT="6392"
export SSL_CERT_FILE="secrets/local-development/ca.pem"
# The licence: script/dev saved it in this data directory, as Sign in with JoobQ would (setup:import-license).
export JOOBQUI_DATA_DIR="tmp/console-dev/selfhosted-data"
# Read only by a non-release build (a --release binary ignores both and trusts only its compiled-in keys / app.joobq.io).
export JOOBQUI_LICENSE_PUBLIC_KEYS_FILE="secrets/local-development/authly_public_keys.json"
export JOOBQUI_PORTAL_URL="https://localhost:4443"

# 1. Inspect current license tier, active seats, and expiry
./bin/joobqui-selfhosted license:status

# 2. Force an online heartbeat to the Control Plane and keep the renewed licence
./bin/joobqui-selfhosted license:refresh

# 3. Run full self-hosted diagnostics (PostgreSQL, Redis, Migrations, License)
./bin/joobqui-selfhosted doctor

# 4. Create a new local operator account via CLI
JOOBQUI_ACCOUNT_PASSWORD="OperatorPass123!" \
  ./bin/joobqui-selfhosted accounts:create operator@example.test operator1 --role operator
```

---

## 3. Start the Polyglot 9-Language Demo (`examples/polyglot-demo`)

The `examples/polyglot-demo/` directory contains realistic Acme Commerce microservices and embedded JoobQ workers for all **9 supported SDK languages**:

| Language | Entry Point | Service Name | Queue | Team |
|----------|-------------|--------------|-------|------|
| **Crystal** | `bin/joobqui-selfhosted --worker` and `--demo-worker` (started by `script/dev-console`) | `core-workflow-engine` | `wf_activities`, `default`, `critical`, `mailers` | `platform-trust` |
| **Python** | `examples/polyglot-demo/python/app.py` | `ai-fraud-billing-service` | `billing-python` | `payments-fintech` |
| **TypeScript** | `examples/polyglot-demo/typescript/app.ts` | `checkout-orchestrator-service` | `orders-typescript` | `commerce-checkout` |
| **Ruby** | `examples/polyglot-demo/ruby/app.rb` | `customer-lifecycle-crm` | `crm-ruby` | `commerce-checkout` |
| **Go** | `examples/polyglot-demo/go/main.go` | `logistics-fulfillment-service` | `fulfillment-go` | `supply-chain-ops` |
| **Rust** | `examples/polyglot-demo/rust/src/main.rs` | `ledger-settlement-service` | `ledger-rust` | `payments-fintech` |
| **Java** | `examples/polyglot-demo/java/App.java` | `risk-compliance-kyc-service` | `compliance-java` | `risk-compliance` |
| **PHP** | `examples/polyglot-demo/php/app.php` | `invoice-vat-pdf-service` | `invoicing-php` | `finance-ops` |
| **.NET** | `examples/polyglot-demo/dotnet/Program.cs` | `erp-inventory-sync-service` | `erp-dotnet` | `supply-chain-ops` |
| **Elixir** | `examples/polyglot-demo/elixir/app.exs` | `reporting-service` | `reporting-elixir` | `data-platform` |

The demo runs on the stack of section 2: `script/polyglot-demo` starts no server of its own, and stops with an error
when `https://localhost:4444` does not answer. The stack's own Crystal workers (`--worker`, `--demo-worker`) are the
tenth language; the script starts the other nine and a continuous traffic generator (`workload_simulator.py`).

In Terminal 1, start the stack and wait for its "ready" line:

```bash
./script/dev-console
```

In Terminal 2:

```bash
# Run in the foreground (Ctrl-C stops the demo's workers, not the stack)
./script/polyglot-demo

# Or in the background (logs in tmp/polyglot-demo/):
./script/polyglot-demo --daemon

# Registered workers, queues, workflows and throughput:
./script/polyglot-demo --status

# Stop the background demo workers (the stack keeps running):
./script/polyglot-demo --stop
```

Then open **https://localhost:4444/ui/** and sign in with `developer@example.test` and the password both scripts print
(`secrets/local-development/password`). Filter the Workers, Queues and Workflows pages by **Team** (`payments-fintech`,
`commerce-checkout`, `supply-chain-ops`, ...) and **Service**.

The workers do not have to trust the stack's certificate authority (`secrets/local-development/ca.pem`):
`script/polyglot-demo` starts a loopback TLS relay (`script/fixtures/tls_relay.py`, `http://127.0.0.1:8080`, port
`POLYGLOT_RELAY_PORT`) and gives it to them as `JOOBQ_GATEWAY_URL`, with `JOOBQUI_SDK_TOKEN` (default
`demo-polyglot-sdk-token`, the value `script/dev-console` gives its server: set both scripts' tokens together, or
neither). Without a Pro key on the stack the workers still run their jobs, and the script says that the workflows are
refused (`402 pro_required`).

---

## 4. Troubleshooting Common Local Issues

- **`open: Permission denied` when writing to `secrets/*`**:
  Files inside `secrets/` are locked to `0444` (read-only) so non-root containers can read them and keys are not overwritten accidentally. Unlock before editing:
  ```bash
  chmod 0600 secrets/encryption_keys
  printf "k1:%s\n" "$(openssl rand -base64 32)" > secrets/encryption_keys
  chmod 0444 secrets/encryption_keys
  ```
- **`Port 4443 / 4444 / 6392 is occupied`**:
  Stop any previous background stack before starting `./script/dev`:
  ```bash
  pkill -f "tmp/console-dev" || true
  ```
- **UI changes not appearing in `./script/dev`**:
  Run `./script/dev --build` to regenerate both `tmp/console-dev/console-ui` (`NUXT_CONTROL_PLANE=true`) and `tmp/console-dev/selfhosted-ui` (`NUXT_CONTROL_PLANE=false`).
