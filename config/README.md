# JoobQ YAML Configuration

This directory contains the YAML configuration for the JoobQ job queue system that JoobQUI runs on.

## Configuration Files

- `joobq.production.yml` - The configuration the application loads

JoobQ looks for `config/joobq.<env>.yml`, where `<env>` comes from `JOOBQ_ENV`, `RACK_ENV` or `CRYSTAL_ENV` (each defaults to `development`), or for the file named by `JOOBQ_CONFIG_FILE`. With `joobq.production.yml` as the only file, **it is used only when one of those is `production`** (`fly.toml` and the Dockerfile set `CRYSTAL_ENV=production`). In any other environment, `CRYSTAL_ENV=development` and `JOOBQ_ENV=test` included, JoobQ starts with its built-in defaults (not these queues, pool sizes or schedulers) and logs "No JoobQ configuration file found, using default configuration". `JOOBQ_ENV=test` is also what lets the specs run (they flush Redis, so the ones that touch Redis stay pending without it).

## Redis

The file points at `localhost:6379` and holds no password. Environment variables override it:

```bash
export REDIS_HOST=redis.internal
export REDIS_PORT=6379
export REDIS_PASS=...            # when your Redis needs a password
export REDIS_POOL_SIZE=200
export REDIS_POOL_TIMEOUT=2.0
```

Those are the settings JoobQ's own store understands. For more, JoobQUI reads its own variables (`src/initializers/redis/config.cr`): `REDIS_URL` (`redis://`, `rediss://` for TLS, `unix://`), `REDIS_USER` (ACL user), `REDIS_TLS`, `REDIS_TLS_VERIFY` (the certificate chain and the host name are checked) and `REDIS_CA_FILE` (authorities added to the system's). When a URL, a user, a database, TLS or a unix socket is given, `src/initializers/joobq.cr` installs a store that honours them (`JoobQUI::ConfiguredRedisStore`) in place of JoobQ's, and the YAML's `redis:` section (host, port, pool) is then not used: the pool is `REDIS_POOL_SIZE`/`REDIS_POOL_TIMEOUT` when set, else the size and timeout the YAML file gave JoobQ (200 and 2.0 in `joobq.production.yml`), else 500 and 2.0. A `REDIS_URL` alone also counts as extended, so it is applied to JoobQ's store too, and JoobQ's delayed-job scheduler (retries, scheduled jobs) is rebuilt on the installed store. Sentinel and Cluster are not supported. See `deploy/selfhosted.env.example`.

The console's live stream opens its own Redis connections from the same settings (`JoobQUI::RedisConfig`); without an extended setting that is `REDIS_HOST`, `REDIS_PORT` and `REDIS_PASS`.

## Job Queues Configured

Based on the existing job classes in `src/jobs/`:

- **email** - EmailJob (3 workers)
- **fail** - FailJob for testing error handling (3 workers)
- **test** - TestJob for general testing (3 workers)

`src/jobs/sealed_email_job.cr` (`SealedEmailJob`, queue `sealed_email`) shows job fields sealed at rest with JoobQ's `encrypted_property`. It is registered with `QueueFactory` and `JobTypes`, but its queue is commented out in `joobq.production.yml`: enable it once `JOOBQUI_PAYLOAD_KEYS` is set on the web and worker processes (a worker refuses to start a queue or schedule of such a class without a key, and, unless `JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS` is on, refuses a job stored in plain text).

## Configuration Structure

`joobq.production.yml` follows this structure:

```yaml
joobq:
  settings:
    default_queue: "default"
    retries: 5
    timeout: "30 seconds"
    timezone: "UTC"
    worker_batch_size: 50

  queues:
    email:
      job_class: "EmailJob"
      workers: 3

  middlewares:
    - type: "throttle"
    - type: "retry"
    - type: "timeout"

  error_monitoring:
    alert_thresholds:
      error: 10
      warn: 50
      info: 100
    time_window: "5 minutes"
    max_recent_errors: 200

  features:
    rest_api: true
    stats: true

  redis:
    host: "localhost"
    port: 6379
    pool_size: 200
    pool_timeout: 2.0

  pipeline:
    batch_size: 500
    timeout: 2.0
    max_commands: 2000
```

## Schedules

The console's Schedules page lists the `schedulers:` section of this file (the file has none yet). It goes under `joobq:`; a scheduler entry has a `timezone` (an IANA zone; JoobQ's own default when left out is `America/New_York`), and `cron_jobs` and/or `recurring_jobs`:

```yaml
  schedulers:
    - timezone: "Europe/Madrid"
      cron_jobs:
        - pattern: "0 8 * * 1-5"       # 5 fields, or 6 with leading seconds
          job: "EmailJob"
          args: {queue: "email", email: "ops@example.com"}
      recurring_jobs:
        - interval: "90 seconds"       # fires on multiples of the interval since the Unix epoch
          job: "TestJob"
```

- `job` must be a class registered for scheduling in `src/initializers/joobq.cr` with `JoobQUI::Schedules::JobTypes.register(EmailJob)`, next to `JoobQ::QueueFactory.register_job_type(EmailJob)` (Crystal cannot turn a class name into a class at run time). `EmailJob`, `FailJob` and `TestJob` are registered.
- `args` become the job's JSON, so any field of the job, `queue` included, can be set. `jid`, `status` and `error` cannot. An argument the job does not have, or one that does not fit, makes the schedule show a `problem` and not run.
- Cron patterns are read as wall-clock time in the entry's zone. At a daylight-saving change a time that does not exist fires shifted forward by the gap, and a time that happens twice fires once, except that a pattern whose hour field is `*` or `*/1` (`*/30 * * * *`, `0 * * * *`) is read as elapsed time and fires at both occurrences.
- An entry's id is derived from its class, pattern or interval, zone and arguments (`emailjob-3f9a1c20`): editing it gives it a new id and starts it unpaused. Identical entries get separate ids.
- **Who fires them**: the web process and any `--worker` process both run `JoobQUI::Schedules::Runner`, which fires each schedule and skips a paused one; whichever process claims a tick in Redis first enqueues it, so running a runner in several processes never doubles a job. This is what lets the shipped `deploy/selfhosted.compose.yml` (app plus an SDK worker, no `--worker`) fire schedules. Since JoobQ 0.8.2 JoobQ itself fires the same YAML entries in `JoobQ.forge` (with its own claim, and no pause), so a `--worker` turns that off (`Schedules::Runner.take_over_yaml_schedules!`) and refuses to start with `JOOBQ_FIRE_YAML_SCHEDULERS=true`. Schedules registered in code with `JoobQ.config.scheduler { ... }` live inside their process and are not listed.

### SDK schedules (`sdk_schedules:`, any job type)

A top-level `sdk_schedules:` section (a sibling of `joobq:` in the same file) schedules jobs an SDK worker runs. Unlike `schedulers:`, the job class need **not** be compiled into JoobQUI (no `JobTypes.register`): the entry names the queue and the SDK job type directly, and the runner writes the job through the same path `POST /api/v1/sdk/jobs` takes, onto a queue any polyglot worker claims.

```yaml
sdk_schedules:
  - name: "nightly-report"
    every: "5 minutes"           # or: cron: "0 9 * * *"
    timezone: "UTC"
    queue: "reports"
    job_type: "GenerateReportJob"
    payload: { kind: "daily" }
    max_retries: 2
    encrypt_fields: []           # sealed with JOOBQUI_PAYLOAD_KEYS, as POST /sdk/jobs seals them
    unique_key: null             # optional dedup key
```

Each entry needs `name`, `queue`, `job_type` and exactly one of `cron` or `every`. An SDK schedule's queue is not required to be one of JoobQ's configured queues. Schedules can also be declared from SDK code at run time with `POST /api/v1/sdk/schedules` (idempotent by name; the runner picks them up without a restart); editing, pausing and deleting any schedule stay in JoobQUI's own API (`/api/v1/schedules`).

## Usage

The configuration is loaded in `src/initializers/joobq.cr` when the application starts:

1. All job classes are loaded via `require "../jobs/*"`, and each is registered with `JoobQ::QueueFactory.register_job_type` (a queue's `job_class` must be one of them) and `JoobQUI::Schedules::JobTypes.register` (a schedule's `job` must be one of them)
2. The YAML file is requested with `JoobQ.initialize_config_with(:file, "config/joobq.production.yml")`, but it is JoobQ's own lookup (described above) that decides whether it is used: set `CRYSTAL_ENV=production`. The path is relative to the working directory, so run the server from the repository root (the Dockerfile copies `config/` into the image's working directory)
3. The Redis settings of the environment are installed (`ConfiguredRedisStore.install_from_env`; a no-op unless an extended option is set)
4. `JoobQPro::Middleware::Metrics` is added to the middlewares

Started with `--worker`, the process also switches JoobQ's own REST API server off (`rest_api_enabled = false`), starts the schedule runner and calls `JoobQ.forge` (starting JoobQ's schedulers and the queue workers), which does not return: that process serves no HTTP and never reaches the migrations or the start-up checks of the web process.

This ensures that job classes are available when queues are created, allowing for proper type-safe queue instantiation.
