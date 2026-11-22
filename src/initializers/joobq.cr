require "../services/bootstrap/join"

# Register job types with QueueFactory before loading YAML config
JoobQ::QueueFactory.register_job_type(EmailJob)
JoobQ::QueueFactory.register_job_type(FailJob)
JoobQ::QueueFactory.register_job_type(TestJob)
JoobQ::QueueFactory.register_job_type(SealedEmailJob)

# The job classes a `schedulers:` entry in the YAML file may name (see JoobQUI::Schedules).
JoobQUI::Schedules::JobTypes.register(EmailJob)
JoobQUI::Schedules::JobTypes.register(FailJob)
JoobQUI::Schedules::JobTypes.register(TestJob)
JoobQUI::Schedules::JobTypes.register(SealedEmailJob)

# JoobQ's configuration, read again. A class variable of the shard reads `JoobQ.config` as soon as the shard is
# required, which src/self_hosted.cr does before it reads the bootstrap file: that first configuration was built
# without the Redis host and port the setup page saved, and the server would talk to the YAML file's Redis
# (spec/support/redis_boot_smoke.cr). JoobQ finds its file as before: JOOBQ_CONFIG_FILE, else
# config/joobq.<JOOBQ_ENV or CRYSTAL_ENV>.yml (config/joobq.production.yml in production), else its defaults.
JoobQ.reset_config
JoobQ.initialize_config
# TLS, an ACL user, a database or a unix socket (REDIS_URL, REDIS_TLS, REDIS_USER ...): JoobQ's own store knows none of
# them, so install one that does. Without them JoobQ keeps its store, and its YAML file. A bad value stops the start here.
JoobQUI::ConfiguredRedisStore.install_from_env(JoobQUI::RedisConfig.current)
# JoobQ built its delayed-job scheduler (retries, scheduled jobs) at the start with the store it had then; hand it the
# installed one, or in a worker it would keep talking to Redis without TLS or the ACL user.
JoobQ.config.delayed_job_scheduler = JoobQ::DelayedJobScheduler.new(JoobQ::RedisStore.instance)
# A worker that joined by token runs on the licence and the Pro key of its server's bundle (verified here like any other).
JoobQUI::Bootstrap::Join.current.try(&.bundle).try { |bundle| JoobQUI::Licensing::ProKeyBinding.join(bundle.licence, bundle.pro) }
# A development build told to trust other Pro verification keys (JOOBQ_PRO_PUBLIC_KEYS; a release build ignores it)
# tells joobq-pro too, before any key is checked.
JoobQUI::Licensing::ProKeyBinding.trust_override!
# The JoobQ Pro key this process runs on: only one issued to this deployment's licence (self-hosted binary only).
JoobQUI::Licensing::ProKeyBinding.apply!
# The Pro metrics middleware records per-queue latency percentiles while a Pro licence is present; without one (yet),
# jobs pass straight through and Core keeps running (see JoobQUI::Pro::LicensedMetrics).
JoobQ.config.middlewares << JoobQUI::Pro::LicensedMetrics.new
# A one-off task (keyspace:migrate, accounts:create ...) starts no collector, percentile or alert loops: it ends in seconds,
# and a migration must not have a metrics loop running beside it.
JoobQUI::Pro.start_metrics unless JoobQUI::Cli.task?(ARGV)
# Keys for the jobs' `encrypted_property` arguments (JOOBQUI_PAYLOAD_KEYS). After the configuration is loaded, which resets
# it, and before the workers start, so a missing or malformed key stops here with a clear line instead of in JoobQ.
JoobQUI::PayloadKeys.check!(worker: ARGV.includes?("--worker"))

if ARGV.includes?("--worker")
  JoobQ.config.rest_api_enabled = false
  JoobQUI::KeyspaceCheck.run                           # a Redis from before JoobQ 0.8 reads as empty: say so in the log
  JoobQUI::Schedules::Runner.take_over_yaml_schedules! # JoobQ 0.8.2 would fire the YAML schedules too: one firer only
  JoobQUI::Schedules::Runner.default.start             # fires the configured schedules, skipping paused ones
  JoobQUI::Licensing::ProKeyBinding.refresh            # follows the key renewals the web process's licence check-in stores
  # Joined by token: follow the server's bundle (a new Pro key in place; other changes restart; a revoked token stops).
  JoobQUI::Bootstrap::Join.current.try { |join| JoobQUI::Shutdown.follow_join(join) }
  JoobQ.forge
end
