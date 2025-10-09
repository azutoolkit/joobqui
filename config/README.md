# JoobQ YAML Configuration

This directory contains YAML configuration files for the JoobQ job queue system.

## Configuration Files

- `joobq.base.yml` - Base configuration with common settings
- `joobq.development.yml` - Development environment configuration
- `joobq.production.yml` - Production environment configuration
- `joobq.test.yml` - Test environment configuration

## Environment Selection

The configuration is loaded based on the `JOOBQ_ENV` environment variable:

```bash
# Development (default)
export JOOBQ_ENV=development

# Production
export JOOBQ_ENV=production

# Test
export JOOBQ_ENV=test
```

## Job Queues Configured

Based on the existing job classes in `/jobs/`:

- **email** - EmailJob with configurable workers and throttling
- **fail** - FailJob for testing error handling
- **test** - TestJob for general testing

## Configuration Structure

Each YAML file follows this structure:

```yaml
joobq:
  settings:
    default_queue: "default"
    retries: 3
    timeout: "30 seconds"
    timezone: "UTC"
    worker_batch_size: 10

  queues:
    queue_name:
      job_class: "JobClassName"
      workers: 5
      throttle:
        limit: 100
        period: "1 minute"

  middlewares:
    - type: "throttle"
    - type: "retry"
    - type: "timeout"
    - type: "metrics"

  error_monitoring:
    alert_thresholds:
      error: 10
      warn: 50
    time_window: "5 minutes"
    max_recent_errors: 100

  features:
    rest_api: true
    stats: true

  redis:
    host: "localhost"
    port: 6379
    pool_size: 10
```

## Usage

The configuration is automatically loaded in `src/config/joobq.cr` when the application starts. The system will:

1. Load the specified YAML configuration file (currently set to `config/joobq.production.yml`)
2. Parse and validate the configuration structure
3. Create queues based on the configuration after job classes are loaded
4. Setup middlewares, error monitoring, and other features
5. Setup any scheduled jobs defined in the configuration

### Configuration Loading Process

The configuration loading follows this sequence:

1. **Job Classes Loading**: First, all job classes are loaded via `require "../../jobs/*"`
2. **YAML Configuration**: The YAML file is loaded and parsed using `JoobQ.initialize_config_with(:file, "config/joobq.production.yml")`
3. **Queue Creation**: Queues are created from the YAML configuration using `JoobQ.load_jobs_from_yaml`
4. **Finalization**: All queues are properly initialized and ready for use

This ensures that job classes are available when queues are created, allowing for proper type-safe queue instantiation.
