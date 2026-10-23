# JoobQ YAML Configuration

This directory contains the YAML configuration for the JoobQ job queue system that JoobQUI runs on.

## Configuration Files

- `joobq.production.yml` - The configuration the application loads

JoobQ looks for `config/joobq.<env>.yml`, where `<env>` comes from `JOOBQ_ENV`, `RACK_ENV` or `CRYSTAL_ENV` (each defaults to `development`). With `joobq.production.yml` as the only file, **it is used only when one of those is `production`** (`fly.toml` sets `CRYSTAL_ENV=production`). In any other environment, `CRYSTAL_ENV=development` and `JOOBQ_ENV=test` included, JoobQ starts with its built-in defaults (not these queues or pool sizes) and logs "No JoobQ configuration file found, using default configuration". `JOOBQ_ENV=test` is also what lets the specs run (they flush Redis, so the ones that touch Redis stay pending without it).

## Redis

The file points at `localhost:6379` and holds no password. Environment variables override it:

```bash
export REDIS_HOST=redis.internal
export REDIS_PORT=6379
export REDIS_PASS=...            # when your Redis needs a password
export REDIS_POOL_SIZE=200
export REDIS_POOL_TIMEOUT=2.0
```

The console's live stream opens its own Redis connection, which reads only `REDIS_HOST`, `REDIS_PORT` and `REDIS_PASS`.

## Job Queues Configured

Based on the existing job classes in `/jobs/`:

- **email** - EmailJob (3 workers)
- **fail** - FailJob for testing error handling (3 workers)
- **test** - TestJob for general testing (3 workers)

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

## Usage

The configuration is loaded in `src/config/joobq.cr` when the application starts:

1. All job classes are loaded via `require "../../jobs/*"`, and each is registered with `JoobQ::QueueFactory.register_job_type` (a queue's `job_class` must be one of them)
2. The YAML file is requested with `JoobQ.initialize_config_with(:file, "config/joobq.production.yml")`, but it is JoobQ's own lookup (described above) that decides whether it is used: set `CRYSTAL_ENV=production`. The path is relative to the working directory, so run the server from the repository root (the Dockerfile copies `config/` into the image's working directory)
3. `JoobQPro::Middleware::Metrics` is added to the middlewares

Started with `--worker`, the process also calls `JoobQ.forge` (starting the schedulers and queue workers) with JoobQ's own REST API server switched off (`rest_api_enabled = false`).

This ensures that job classes are available when queues are created, allowing for proper type-safe queue instantiation.
