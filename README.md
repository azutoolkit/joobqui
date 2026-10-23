# JoobQUI

**An Operator Console for JoobQ Job Queues and Workflows**

JoobQUI is a web console for monitoring and operating [JoobQ](https://github.com/azutoolkit/joobq) – live queue and worker state, dead letters and the durable workflows of [joobq-pro](https://github.com/azutoolkit/joobq-pro), behind a sign-in.

---

## 🌟 Overview

JoobQUI is a Crystal service built on the Azu web framework. Its only user interface is a Nuxt console (`frontend/`), which the service serves as static files under `/ui/`. The console talks to a JSON + WebSocket API at `/api/v1`, which the same service provides.

The server-rendered HTML app that used to live in `src/` (Crinja page templates, the old dashboard, pricing and Stripe checkout, onboarding, legal and password pages) has been removed. `GET /` now redirects to `/ui/` and `GET /accounts/new` to `/ui/signup`.

### Why JoobQUI?

- **Real-Time Monitoring**: Live updates over a WebSocket stream: lifecycle events, throughput and latency percentiles
- **Queue Operations**: Pause, resume, clear and change the concurrency of a queue
- **Dead Letters**: Inspect dead jobs, re-drive or purge them one by one or in bulk
- **Durable Workflows**: A live graph per run, event history with time travel, signals, cancel, terminate, step retry and re-drive
- **Workers**: See the registered worker nodes
- **Secure Access**: Sign-in with accounts (sign-up is closed unless you open it), session cookies that can be revoked, and bearer tokens for scripts

---

## ✨ Key Features

### 📊 Overview

- **Live KPIs**: Throughput, queue depth and latency percentiles (p50, p95, p99), for all queues or one
- **Time windows**: 1 minute up to 7 days
- **Connection state**: The console shows whether its live stream is connected

### 🔀 Workflows

- **Runs**: List, filter by status or name, search by run id
- **Graph and timeline**: The steps of a run, drawn as a graph
- **Event history**: Every event of a run, with time travel (the page folds the history up to the scrubbed position)
- **Operator actions**: Start a registered workflow, signal, query, cancel (with compensation), terminate, retry a failed step, re-drive a finished run

### 📈 Queues, Dead Letters and Workers

- **Queues**: Depth, throughput, pause / resume / clear, concurrency
- **Dead letters**: Browse, re-drive and purge, in bulk, with the outcome of each job reported
- **Workers**: The registered worker nodes, and whether they are reporting

### 🔐 Security

- **Accounts**: Sign in with your email and password (accounts live in PostgreSQL, passwords are bcrypt hashed). New accounts come from the command line, or from the console's sign-up page where `JOOBQUI_SIGNUP` allows it (see below)
- **Sessions**: Encrypted, signed cookies valid for one hour; signing out revokes the session on the server (the revocation is kept in Redis)
- **Throttling**: Repeated failed sign-ins (per user and client) and every sign-up attempt (per client, wherever sign-up is not closed) are rate limited
- **API tokens**: Bearer tokens for scripts; the server stores only their SHA-256 hashes

The full list of API calls is in [`frontend/docs/api-contract.md`](frontend/docs/api-contract.md).

---

## 🚀 Getting Started

### Prerequisites

- **Crystal**: 1.22.1 (see `.tool-versions`; the Dockerfile and CI use 1.22.0; `shard.yml` allows >= 1.14.0)
- **Redis**: JoobQ's store, the live event stream and session revocations
- **PostgreSQL**: The `accounts` table (the CI runs 16)
- **Node.js** 20.19+ or 22.12+ and **pnpm**: To build the console
- **Read access to the private `azutoolkit/joobq-pro` repository**: `shards install` fetches it

### Installation

1. **Clone the repository:**

   ```bash
   git clone https://github.com/azutoolkit/joobqui.git
   cd joobqui
   ```

2. **Install dependencies:**

   ```bash
   shards install
   ```

3. **Build the server:**

   ```bash
   shards build joobqui          # bin/joobqui (the same as: crystal build src/app.cr -o bin/joobqui)
   shards build                  # or both targets: bin/joobqui and bin/joobqui-demo-worker
   ```

4. **Build the console** (the server serves it from `frontend/.output/public` below):

   ```bash
   (cd frontend && pnpm install && NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm generate)
   ```

5. **Configure your environment.** The database must exist; the `accounts` table is created when `bin/joobqui` starts (also for the tasks below). Run everything from the repository root: JoobQ's settings are read from `config/joobq.production.yml` relative to the working directory, and only when `CRYSTAL_ENV=production` (otherwise JoobQ starts with its defaults and logs "No JoobQ configuration file found").

   ```bash
   export CRYSTAL_ENV=production                                # so JoobQ loads config/joobq.production.yml; also adds HSTS
   export DATABASE_URL=postgres://localhost:5432/joobqui_dev   # required
   export SESSION_SECRET=$(openssl rand -hex 32)                # required
   export REDIS_HOST=localhost REDIS_PORT=6379                  # the defaults; REDIS_PASS if your Redis needs one
   export HOST=127.0.0.1 PORT=8080                              # local only; the defaults are 0.0.0.0 and 4000
   export JOOBQUI_UI_DIR=frontend/.output/public                # the default is public/ui
   ```

6. **Create an account.** Sign-up in the console is closed by default (`JOOBQUI_SIGNUP`, see "Sign-up" below), so make the first account from the command line. It asks for the password twice, or reads `JOOBQUI_ACCOUNT_PASSWORD`:

   ```bash
   ./bin/joobqui accounts:create you@example.com yourname
   ```

7. **Run the server:**

   ```bash
   ./bin/joobqui
   ```

8. **Open the console:** go to `http://localhost:8080/`. It redirects to `/ui/`, and from there to the sign-in page. Sign in with the account's email.

Without a workflow worker the console still shows queues and dead letters. `bin/joobqui-demo-worker` (built by `shards build`, source `src/demo_worker.cr`) is a worker you can run against the same Redis to see workflows live; it registers the `smoke-test`, `order-fulfilment` and `ledger-close` workflows.

---

## 📖 Usage

### Configuration

Server settings come from environment variables (below). JoobQ's own settings (queues, middlewares, Redis pool, pipeline) are loaded from `config/joobq.production.yml` when `CRYSTAL_ENV=production`; see [`config/README.md`](config/README.md). The Redis password is not in that file: set `REDIS_PASS` when your Redis needs one (it overrides the file).

### Running in Development

```bash
crystal run src/app.cr          # with the environment variables above
```

To work on the console alone, with a built-in synthetic backend and no server:

```bash
cd frontend && pnpm install && pnpm dev     # http://localhost:3000, see frontend/README.md
```

### Running in Production

```bash
shards build joobqui --release
./bin/joobqui    # with the environment variables below; the Docker build also passes --static
```

### Docker Deployment

`azutoolkit/joobq-pro` is a private repository, so building needs a token that can read it. It is passed as a
BuildKit secret and is never stored in the image. The image builds the console and the server; the demo worker is not part of it.

```bash
# Build Docker image
export GITHUB_TOKEN=...   # read access to azutoolkit/joobq-pro
docker build --secret id=github_token,env=GITHUB_TOKEN -t joobqui .

# Run container (the server listens on PORT, 4000 unless you set it)
docker run -p 8080:8080 \
  -e PORT=8080 \
  -e REDIS_HOST=redis \
  -e DATABASE_URL=postgresql://user:pass@db:5432/joobqui \
  -e SESSION_SECRET=your-long-random-secret \
  joobqui
```

The Dockerfile's last stage copies only `bin/` and `public/`, so the image has no `config/joobq.production.yml`. The server still starts, with JoobQ's default settings. To use the file, mount it at `/root/config/joobq.production.yml` (the working directory is `/root`) and set `CRYSTAL_ENV=production`, or point `JOOBQ_CONFIG_FILE` at it; JoobQ only picks that file up in a `production` environment.

A new deployment has no accounts, and sign-up is closed by default, so nobody can sign in until you make one. Run the task inside the container, with the same environment (the binary is `./joobqui` in the image's working directory):

```bash
docker run --rm -it -e PORT=8080 -e REDIS_HOST=redis -e DATABASE_URL=... -e SESSION_SECRET=... joobqui ./joobqui accounts:create you@example.com yourname
```

Or set `JOOBQUI_SIGNUP=invite` (and hand out `./joobqui invites:create` codes) or `JOOBQUI_SIGNUP=open`.

### Fly.io Deployment

JoobQUI includes a `fly.toml` configuration for easy deployment (it sets `PORT=8080` and checks `GET /joobq/health/check`):

```bash
# Login to Fly.io
fly auth login

# Deploy (the build needs read access to the private joobq-pro repository)
fly deploy --build-secret github_token="$GITHUB_TOKEN"
```

The first account has to be made from inside a running machine (`./joobqui accounts:create EMAIL USERNAME`, with the app's environment), unless you deploy with `JOOBQUI_SIGNUP` set to `open` or `invite`.

Fly's proxy sits in front of the app, so for the sign-up and sign-in limits to count real clients, set `JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP`. `fly.toml` does not set it yet.

---

## 🧭 Operator console and API

The console (`frontend/`) covers queues, dead letters, workers and durable
[joobq-pro workflows](https://github.com/azutoolkit/joobq-pro): a live workflow graph, event history with time
travel, and operator actions. It talks to a JSON + WebSocket API at `/api/v1`, defined in
[`frontend/docs/api-contract.md`](frontend/docs/api-contract.md).

```bash
# Scripts can use bearer tokens; the server stores only their SHA-256 hashes
echo -n "$TOKEN" | shasum -a 256 | cut -d" " -f1        # put the hash in JOOBQUI_API_TOKENS (comma-separated)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8080/api/v1/queues
```

**Sign-up.** Who may create an account through the API is set by `JOOBQUI_SIGNUP`:

- `closed` (the default, and what any other value means): `POST /api/v1/accounts` answers `403 sign_up_closed`. Accounts are made from the command line
- `invite`: the request must carry an `invite` code (`403 invite_required` otherwise). A code works once and expires (7 days by default); Redis keeps only a hash of it, and a code whose sign-up is refused is given back with the lifetime it had left. An administrator makes one with `./bin/joobqui invites:create [DAYS]`
- `open`: anyone may sign up

`GET /api/v1/capabilities` reports the setting as `sign_up`, and the console shows its sign-up link and form accordingly.

`POST /api/v1/accounts` with `{email, username, password}` (plus `invite` in `invite` mode) needs no sign-in, but does need the
`X-Requested-With: joobqui` header. It answers `201 {user}` (the email the account signs in with), or `422` with the reasons in
`message`. Where sign-up is not closed, every client may make at most 10 attempts in 10 minutes (`429 rate_limited` after that; the check and the count are one step, so a burst of parallel requests cannot all get through). Behind a reverse proxy, set `JOOBQUI_CLIENT_IP_HEADER`, or every visitor counts as one client. Emails are stored trimmed and
lower-cased, and sign-in is by email: `POST /api/v1/session` with `{user, password}`, where `user` is the email. A password needs 8 or more characters (at most 72 bytes, bcrypt's limit; a longer one is a `422`) with upper and lower case letters, a digit and a
special character (one of `!@#$%^&*()_+-=[]{}|;:,.<>?`); a username is 3 to 30 letters, digits or underscores. New accounts are active.

**Command-line tasks.** `bin/joobqui` runs one task instead of the server when its first argument names one (they need the same `DATABASE_URL` and `SESSION_SECRET`, and Redis for invites, and work whatever `JOOBQUI_SIGNUP` says):

```bash
./bin/joobqui accounts:create EMAIL USERNAME   # the password comes from JOOBQUI_ACCOUNT_PASSWORD, or is asked for twice (no echo)
./bin/joobqui invites:create [DAYS]            # prints a one-use sign-up invite code, valid for DAYS (1 to 365, default 7)
```

Any first argument shaped like `task:name` that is not one of these is refused with the usage and exit status 1; it does not start the server.

**Redirects.** `GET /` redirects (302) to `/ui/` and `GET /accounts/new` to `/ui/signup`. A signed-out visitor of any other path
outside the public ones (`/`, `/accounts/new`, `/joobq/health/check*`, `/api/v1/*`, `/ui/*`) is sent to `/ui/login?redirect_to=<path>`.

A workflow worker (`bin/joobqui-demo-worker` shows one) runs the engine and publishes live events; without one the console still shows queues and dead letters.
`script/e2e` runs the whole stack under a real browser ([`frontend/docs/e2e.md`](frontend/docs/e2e.md)); `frontend/README.md` covers
the console's own development and mock mode.

---

## 🏗️ Architecture

JoobQUI is built with:

- **[Crystal](https://crystal-lang.org/)**: High-performance, type-safe language
- **[Azu Framework](https://azutoolkit.com/)**: Web framework: the HTTP server, the router for the two redirects, and the handler pipeline
- **[CQL](https://github.com/azutoolkit/cql)**: Type-safe ORM for Crystal (the `accounts` table)
- **[JoobQ](https://github.com/azutoolkit/joobq)** and **[joobq-pro](https://github.com/azutoolkit/joobq-pro)**: Job queues, workers and durable workflows
- **[Nuxt](https://nuxt.com/)** console in `frontend/`: Vue, Pinia, Tailwind, built with `nuxt generate` into static files
- **WebSockets**: `GET /api/v1/stream`, the live feed
- **Redis**: Job storage, the event stream, session revocations
- **PostgreSQL**: Accounts

A request goes through (see `src/handlers/stack.cr`): error rescue, request logging, security headers, the static console (`/ui/`), the session loader, the sign-in check, the `/api/v1` handler, and JoobQ's own REST handler (`/joobq/*`); what is left reaches the Azu router, which has only the two redirects. An unknown path gets an error response; Azu renders `public/templates/error.html` (path set in `src/joobqui.cr`, relative to the working directory) for callers that accept HTML.

---

## 🛠️ Development

### Project Structure

```
joobqui/
├── src/
│   ├── app.cr              # Entry point: builds the schema, runs a command-line task or starts the server
│   ├── cli.cr              # The tasks accounts:create and invites:create
│   ├── joobqui.cr          # Main module: includes Azu, the sign-in whitelist
│   ├── api.cr, api/        # The /api/v1 server: handler, router, auth, sign-up policy and invites, static console, live stream, resources/
│   ├── config/             # api, database (accounts table), joobq, sessions
│   ├── endpoints/          # The two redirects: / and /accounts/new
│   ├── handlers/           # Request pipeline (stack), session handlers, security headers
│   ├── models/             # AccountRecord, UserSession
│   ├── services/           # AccountService, SessionsService, BaseService, EmailService
│   ├── utils/              # SessionRevocations
│   ├── workflows/          # The smoke-test workflow the API can start
│   ├── demo/, demo_worker.cr  # Demo workflows and a worker for them (not part of the Docker image)
├── frontend/               # The Nuxt console (see frontend/README.md)
├── config/                 # JoobQ YAML configuration (joobq.production.yml)
├── jobs/                   # Job definitions behind the email, fail and test queues
├── public/                 # templates/error.html (Azu's error page); build-config.js and fonts/ are leftovers that nothing references; the Docker image adds public/ui (the built console)
├── script/e2e              # The end to end run against the real stack
└── spec/                   # Crystal specs
```

### Running Tests

The Crystal specs **flush the Redis database they use**, so the ones that touch Redis only run when `JOOBQ_ENV=test` is set (without it they are marked pending). Loading the app also needs `DATABASE_URL` and `SESSION_SECRET`, and `AccountService`'s spec creates the `accounts` table in that database. Point them at a throwaway Redis and a throwaway database, never one you care about:

```bash
export JOOBQ_ENV=test
export REDIS_HOST=localhost REDIS_PORT=6391                     # a Redis meant for tests
export DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test
export SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef
crystal spec
```

On macOS, four examples in `spec/api/static_ui_spec.cr` fail because the temp directory is a symlink; run with `TMPDIR=/private/tmp` to avoid it.

`.github/workflows/ci.yml` sets this up with service containers, and also runs the console checks (`pnpm typecheck`, `pnpm test`, `pnpm build`, `pnpm test:e2e` in `frontend/`).

`script/e2e` builds everything and drives the built console in a real browser against a real joobqui, Redis, Postgres and a workflow worker. It starts its own Redis (port 6390 by default) and refuses to run against one that is not empty; see [`frontend/docs/e2e.md`](frontend/docs/e2e.md).

### Code Quality

```bash
# Run Crystal formatter
crystal tool format
```

### Contributing

We welcome contributions! Please follow these steps:

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Write tests for your changes
4. Ensure all tests pass (`crystal spec`, with the environment above)
5. Format your code (`crystal tool format`)
6. Commit your changes (`git commit -am 'Add amazing feature'`)
7. Push to the branch (`git push origin feature/amazing-feature`)
8. Open a Pull Request

Please ensure your PR:

- Includes tests for new functionality
- Updates documentation as needed
- Follows Crystal coding conventions
- Includes a clear description of changes

---

## 📝 API Integration

JoobQUI exposes a JSON + WebSocket API under `/api/v1` (capabilities, session, accounts, workflows, queues, dead letters, workers, telemetry, live stream). The calls, payloads and error codes are in [`frontend/docs/api-contract.md`](frontend/docs/api-contract.md).

The JoobQ library's own REST endpoints are also mounted under `/joobq/` (enqueue a job, the job registry, error statistics, pipeline statistics, retrying and dead jobs). Apart from `GET /joobq/health/check`, which is public, they need a signed-in browser session.

---

## 🔧 Configuration Options

### Session Configuration

Sessions are encrypted, signed cookies (`src/config/sessions.cr`, excerpt):

```crystal
Session.configure do |c|
  c.timeout = 1.hour
  c.secret = ENV["SESSION_SECRET"]
  c.session_key = "joobqui.session"
end
```

Signing out records the session in Redis (`joobqui:revoked:<session id>`), so a copied cookie stops working.

### JoobQ Configuration

Queues come from `config/joobq.production.yml`, and each queue's `job_class` must be registered in `src/config/joobq.cr` (`EmailJob`, `FailJob` and `TestJob`, defined in `jobs/`). See [`config/README.md`](config/README.md).

---

## 🚢 Deployment

### Environment Variables

Required environment variables:

```bash
DATABASE_URL=postgresql://user:pass@host:5432/dbname
SESSION_SECRET=your-long-random-secret
```

Optional ones:

| Variable | Default | Description |
|----------|---------|-------------|
| `HOST` | `0.0.0.0` | Address the server binds to (use `127.0.0.1` for local only) |
| `PORT` | `4000` | HTTP port (`fly.toml` sets 8080) |
| `CRYSTAL_ENV` | `development` | `production` loads `config/joobq.production.yml` (any other value starts JoobQ with its defaults), adds HSTS and makes the session refuse the default secret |
| `REDIS_HOST`, `REDIS_PORT` | `localhost`, `6379` | Redis (override `config/joobq.production.yml`) |
| `REDIS_PASS` | none | Redis password. The console's live-stream connection reads only this variable, `REDIS_HOST` and `REDIS_PORT` |
| `REDIS_POOL_SIZE`, `REDIS_POOL_TIMEOUT` | `200`, `2.0` from the YAML file when it is loaded (`production`); `500`, `2.0` otherwise | JoobQ's Redis pool |
| `JOOBQUI_SIGNUP` | `closed` | Who may sign up through the API: `open`, `invite` (needs an invite code) or `closed`; any other value is read as `closed` |
| `JOOBQUI_ACCOUNT_PASSWORD` | | The password for `bin/joobqui accounts:create` (it asks for one when this is unset) |
| `JOOBQUI_CLIENT_IP_HEADER` | none | The header a trusted reverse proxy sets to the caller's address (`Fly-Client-IP` on Fly), used for the sign-up and sign-in limits. Without it every request behind a proxy counts as one client. Set it only when clients cannot forge the header |
| `JOOBQUI_UI_DIR` | `public/ui` | Where the built console is served from, under `/ui/` |
| `JOOBQUI_API_TOKENS` | none | Comma-separated SHA-256 hashes of bearer tokens for scripts |
| `JOOBQUI_STREAM_PING_SECONDS` | `25` | How often (1 to 3600) the live stream checks that a connection's session is still valid |
| `LOG_LEVEL` | `INFO` | Read through Crystal's `Log.setup_from_env`, which JoobQ calls |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_FROM_NAME` | | Used by `EmailService`, which `jobs/email_job.cr` needs |
| `CRYSTAL_WORKERS` | | Read by the Crystal runtime (worker thread count); CI runs the specs with 1 and 4 |
| `JOOBQ_PRO_LICENSE` | | Read by joobq-pro (`JoobQPro::License`) |
| `JOOBQ_ENV` | | Set to `test` to let the specs run (and flush Redis) |

Nothing reads `STRIPE_*`, `BETA_*` or the pricing variables any more (CI and `script/e2e` still export dummy `STRIPE_*` values, which do nothing).

### Performance Tuning

For high-traffic deployments:

- Increase Redis pool size (`REDIS_POOL_SIZE`)
- Deploy multiple instances behind a load balancer (the sign-in throttle is kept in memory, per process)
- Give Redis a `noeviction` or `volatile-*` memory policy, so a session revocation is not evicted and forgotten

---

## 📊 Monitoring

JoobQUI itself can be monitored through:

- Health check endpoint: `GET /joobq/health/check` (served by the JoobQ library, public)
- The `X-Request-Id` header, echoed on every `/api/v1` response and included in its error bodies
- Application logs on standard output
- Redis monitoring tools
- PostgreSQL query performance

---

## 🤝 Support

- **Issues**: [GitHub Issues](https://github.com/azutoolkit/joobqui/issues)
- **Discussions**: [GitHub Discussions](https://github.com/azutoolkit/joobqui/discussions)
- **Documentation**: [Full Documentation](https://azutoolkit.com/joobqui)
- **JoobQ Documentation**: [JoobQ Docs](https://github.com/azutoolkit/joobq)

---

## 📄 License

JoobQUI is released under the [MIT License](LICENSE).

---

## 👥 Contributors

- **[Elias J. Perez](https://github.com/eliasjpr)** - Creator and Maintainer

---

## 🙏 Acknowledgments

- [JoobQ](https://github.com/azutoolkit/joobq) - The powerful job queue system that powers this UI
- [Azu Framework](https://azutoolkit.com/) - Modern web framework for Crystal
- [Crystal Language](https://crystal-lang.org/) - Fast, type-safe compiled language
- The Crystal community for their continuous support

---

## 🗺️ Roadmap

- [ ] Advanced filtering and search capabilities
- [ ] Job comparison and diff views
- [ ] Custom dashboard widgets
- [ ] Email/Slack notifications for critical events
- [ ] Job execution timeline visualization
- [ ] API rate limiting and authentication
- [ ] Multi-tenancy support
- [ ] Enhanced metrics and analytics
- [ ] Job dependency graphs
- [ ] Batch operations interface

---

**Made with ❤️ using Crystal**
