# Local Development Guide — JoobQUI and the Polyglot Demo

This guide walks through starting and testing **JoobQUI** locally:

1. **The server and its console** (`bin/joobqui-selfhosted` on `https://localhost:4444/ui/`)
2. **Acme Commerce Polyglot Microservices Demo** (`examples/polyglot-demo/` across 9 languages)

JoobQUI is free, MIT-licensed software. A local server needs no licence, no portal and no key: workflows, batches, rate
limits, single sign-on and audit streaming are on in every build.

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
# 1. Install Crystal dependencies (joobq and joobq_pro are public shards)
shards install

# 2. Install Frontend Nuxt dependencies
(cd frontend && pnpm install --frozen-lockfile)

# 3. Build the binary
shards build joobqui-selfhosted
```

---

## 2. Start the Local Stack (`./script/dev`)

`./script/dev` (`script/dev-console`) provisions a local PostgreSQL database (`joobqui_local_selfhost`), generates a local TLS CA (`secrets/local-development/ca.pem`), and starts:

- **The console and API** on `https://localhost:4444/ui/`
- **Dedicated Local Redis** on `127.0.0.1:6392`
- **Queue Worker** (`bin/joobqui-selfhosted --worker`)
- **Demo Workflow Worker** (`bin/joobqui-selfhosted --demo-worker`)

### Step 2.1 — Launch the Stack

```bash
./script/dev
```

*(Use `./script/dev --build` after modifying Crystal or Vue/TypeScript files to recompile the binary and the console bundle before starting.)*

When ready, the terminal prints the console's address, the admin email (`developer@example.test`) and where the
generated password is kept. To read the password at any time:

```bash
cat secrets/local-development/password
```

*(Optional)* Trust the local development CA in macOS Keychain so your browser shows a green lock on `https://localhost:4444`:

```bash
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain secrets/local-development/ca.pem
```

### Step 2.2 — Test the Console (`https://localhost:4444/ui/`)

1. Open **https://localhost:4444/ui/** and sign in with `developer@example.test` and the password from `secrets/local-development/password`.
2. **Queues, Jobs & Workflows**:
   - Visit **Queues** (`/ui/queues`), **Jobs** (`/ui/jobs`), **Dead Letters** (`/ui/dlq`), and **Workflows** (`/ui/workflows`) to inspect live jobs (`TestJob`, `FailJob`) and workflows (`smoke-test`, `order-fulfilment`, `ledger-close`).
3. **Local Users & API Tokens (`/ui/access`)**:
   - Create or manage accounts and API tokens. There is no seat limit.
4. **Settings (`/ui/settings`)**:
   - Connections, sign-in and single sign-on, mail, security, retention, workflows and alerts.

### Step 2.3 — Test the CLI (`./bin/joobqui-selfhosted`)

In a second terminal, export the local environment variables and run the CLI commands:

```bash
export DATABASE_URL="postgres://localhost:5432/joobqui_local_selfhost"
export SESSION_SECRET="$(cat secrets/local-development/session_secret)"
export REDIS_HOST="127.0.0.1"
export REDIS_PORT="6392"

# 1. Run the diagnostics (PostgreSQL, Redis, session secret)
./bin/joobqui-selfhosted doctor

# 2. Create a new local operator account via CLI
JOOBQUI_ACCOUNT_PASSWORD="OperatorPass123!" \
  ./bin/joobqui-selfhosted accounts:create operator@example.test operator1 --role operator
```

### Without the script

The server also runs by hand from the repository root, with a throwaway PostgreSQL database and Redis. With nothing
configured it serves the setup page (the setup code is in its log), which asks for PostgreSQL, Redis and the public
address and generates the secrets; with `DATABASE_URL` and `SESSION_SECRET` in the environment it just starts:

```bash
(cd frontend && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)
JOOBQUI_DATA_DIR=tmp/data HOST=127.0.0.1 PORT=8080 JOOBQUI_UI_DIR=frontend/.output/public ./bin/joobqui-selfhosted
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
neither).

---

## 4. Troubleshooting Common Local Issues

- **`Port 4444 / 6392 is occupied`**:
  Stop any previous background stack before starting `./script/dev`:
  ```bash
  pkill -f "tmp/console-dev" || true
  ```
- **UI changes not appearing in `./script/dev`**:
  Run `./script/dev --build` to regenerate the console bundle.
