# Local Development Guide: JoobQUI and the Polyglot Demo

This guide starts and tests JoobQUI on your machine:

1. **The server and its console** (`bin/joobqui-selfhosted` on `https://localhost:4444/ui/`), with its workers and a Redis
2. **The Acme Commerce polyglot demo** (`examples/polyglot-demo/`, SDK workers in 9 languages)

---

## 1. Prerequisites & One-Time Setup

Install these tools first:

- **Crystal** `>= 1.22.2` (`crystal --version`)
- **PostgreSQL** `14+` running on `localhost:5432` (with permission to create local databases; `psql` and `createdb` on `PATH`)
- **Redis** (`redis-server` and `redis-cli` on `PATH`)
- **Node.js** `20+` & **pnpm** (`corepack enable`)
- **OpenSSL** & **Python 3** (the local scripts use them to make the TLS certificate and the secrets)
- *(Optional for the Polyglot Demo)* the toolchains of the SDK languages you want to see: Python 3 runs the Python worker and the traffic generator, Node the TypeScript worker; Ruby, Go, Rust (`cargo`), Java (`javac`), PHP, .NET and Elixir (1.16 or newer, Hex) each run one worker (a worker whose toolchain is missing only fails in its log in `tmp/polyglot-demo/`)

Install the Crystal shards and the frontend dependencies once, from the repository root:

```bash
# 1. Install Crystal dependencies
shards install

# 2. Install the console's dependencies
(cd frontend && pnpm install --frozen-lockfile)
```

---

## 2. Start the Local Stack (`./script/dev`)

`./script/dev` (`script/dev-console`) creates the PostgreSQL database `joobqui_local_selfhost`, makes a local TLS certificate authority (`secrets/local-development/ca.pem`), builds the server (`tmp/console-dev/selfhosted`) and the console (`tmp/console-dev/selfhosted-ui`), runs the migrations, creates the admin account `developer@example.test`, and starts:

- **The server and its console** on `https://localhost:4444/ui/`
- **A Redis of its own** on `127.0.0.1:6392`
- **A queue worker** (`--worker`)
- **A demo workflow worker** (`--demo-worker`)

The stack sets its connections in the environment (`DATABASE_URL`, `REDIS_HOST`, `REDIS_PORT`, `SESSION_SECRET`), so the setup page does not open. Workflows run with no key: JoobQ Pro is part of the `joobq` shard.

### Step 2.1: Launch the Stack

```bash
./script/dev
```

Use `./script/dev --build` after you change Crystal or Vue/TypeScript files: it rebuilds the server and the console before it starts. `./script/dev --setup-only` prepares the database and the builds and starts nothing.

When ready, the terminal prints:

```text
Console              : https://localhost:4444/ui/
Admin Email          : developer@example.test
Password             : <generated-password> (from secrets/local-development/password)
Local CA certificate : secrets/local-development/ca.pem
The console is ready on https://localhost:4444/ui/. Ctrl-C stops the stack.
```

To read the generated password at any time:

```bash
cat secrets/local-development/password
```

*(Optional)* Trust the local development CA in the macOS Keychain, so your browser accepts `https://localhost:4444`:

```bash
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain secrets/local-development/ca.pem
```

### Step 2.2: Test the Console (`https://localhost:4444/ui/`)

1. Open **https://localhost:4444/ui/** and sign in with `developer@example.test` and the password from `secrets/local-development/password`.
2. **Queues, Jobs & Workflows**:
   - Visit **Queues** (`/ui/queues`), **Jobs** (`/ui/jobs`), **Dead Letters** (`/ui/dlq`), and **Workflows** (`/ui/workflows`) to inspect live jobs (`TestJob`, `FailJob`) and workflows (`smoke-test`, `order-fulfilment`, `ledger-close`).
3. **Accounts & API Tokens (`/ui/access`)**:
   - Create or manage accounts and API tokens.
4. **Settings (`/ui/settings`)**:
   - Open **Settings** to see what the console manages. A value the stack set in the environment shows as locked.

### Step 2.3: Test the Command-Line Tasks

In a second terminal, export the stack's environment and run the tasks with the binary the stack built:

```bash
export DATABASE_URL="postgres://localhost:5432/joobqui_local_selfhost"
export SESSION_SECRET="$(cat secrets/local-development/session_secret)"
export JOOBQUI_SECRETS_KEY="$(cat secrets/local-development/secrets_key)"
export REDIS_HOST="127.0.0.1"
export REDIS_PORT="6392"
export JOOBQUI_DATA_DIR="tmp/console-dev/selfhosted-data"

# 1. Check PostgreSQL, Redis and the session secret
./tmp/console-dev/selfhosted doctor

# 2. Create an operator account
JOOBQUI_ACCOUNT_PASSWORD="OperatorPass123!" \
  ./tmp/console-dev/selfhosted accounts:create operator@example.test operator1 --role operator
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
  Run `./script/dev --build` to rebuild the server and the console (`tmp/console-dev/selfhosted-ui`).
