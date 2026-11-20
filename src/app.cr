require "./joobqui"
require "./demo_worker"

if ARGV.includes?("--demo-worker")
  JoobQUI::DemoWorker.run
  exit 0
end

if ARGV == ["doctor"]
  exit JoobQUI::Cli.doctor(STDOUT, STDERR)
end

license_settings = begin
  (JoobQUI::Cli.task?(ARGV) || ARGV == ["migrate"]) ? (JoobQUI::Licensing::Settings.from_store rescue nil) : JoobQUI::Licensing::Settings.from_store
rescue ex : JoobQUI::Licensing::Failure
  # One line naming what is wrong (no stack trace, no secret).
  STDERR.puts(ex.code == "license_not_connected" ? "ERROR: this server is not connected to JoobQ. Run `joobqui-selfhosted connect`, start it with JOOBQUI_ENROLLMENT_TOKEN, or start it without JOOBQUI_SETUP=off and sign in with JoobQ in the setup page." : "ERROR: the saved licence cannot be used (#{ex.code}). Start the server and sign in with JoobQ again in the setup page.")
  exit 1
end
if ls = license_settings
  JoobQUI::Licensing::DeploymentVerifier.current = JoobQUI::Licensing::DeploymentVerifier.new(ls)
end

JoobQUI.boot_checks!
if JoobQUI.database_configured?
  JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }
end

if ARGV == ["migrate"]
  puts(JoobQUI.database_configured? ? "Database migrations complete." : "DATABASE_URL not configured; using Redis-only storage.")
  exit 0
end

exit JoobQUI::Cli.run(ARGV) if JoobQUI::Cli.task?(ARGV)
JoobQUI::KeyspaceCheck.run # a Redis from before JoobQ 0.8 reads as empty: say so in the log

license_settings = license_settings.not_nil!
license_verifier = JoobQUI::Licensing::DeploymentVerifier.current || JoobQUI::Licensing::DeploymentVerifier.new(license_settings)
JoobQUI::Licensing::DeploymentVerifier.current = license_verifier
# A deployment with no stored Pro key checks in before the server builds its Pro objects, so its first start has Pro.
checked_in = license_verifier.first_check_in!
license_verifier.start_background_heartbeat!(first_after: checked_in ? 15.minutes : Time::Span.zero)
JoobQUI::Pro.start_metrics # the alert evaluator and collector, when the first check-in brought the key

# The Settings page and the Licence card (admins, console sessions): saved settings, connection tests, the restart.
settings_admin = JoobQUI::Settings.self_hosted(license_verifier, JoobQUI::Bootstrap::JoobQConnect.new)
# Settings → Workers: join tokens, and the bundle a `--worker` started elsewhere with one fetches (needs PostgreSQL).
worker_join = if JoobQUI.database_configured?
                JoobQUI::Api::WorkerJoin::Setup.new(JoobQUI::WorkerJoinTokenRepository.new,
                  -> { JoobQUI::Settings.worker_bundle(settings_admin, license_verifier) }, Azu::CONFIG.tls?)
              end
api = JoobQUI.api_server(settings: settings_admin, worker_join: worker_join).start
settings_watch = JoobQUI::Settings.watch_live(settings_admin)
# Fire the configured schedules from the web process too, so the shipped deploy/selfhosted.compose.yml (app plus an
# SDK worker, no `--worker`) still runs `schedulers:` and `sdk_schedules:` entries. The Redis tick claim means running
# a runner here as well as in any `--worker` process never doubles a job.
schedule_runner = JoobQUI::Schedules::Runner.default.start
licensed_stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Licensing::SafeRequestLog.new,
  before_console: JoobQUI::Licensing::LicensedGate.new(license_settings, license_verifier),
  probes: JoobQUI::Handlers::Probes.default)

JoobQUI.start licensed_stack
# The server has stopped (SIGINT or SIGTERM): stop the API's background work, the workflow workers, JoobQ's schedulers and
# queues, then give the leases back so another instance takes over (see JoobQUI::Shutdown). Exit 3 when a step failed or
# ran out of time, like a `--worker` process that had to abandon jobs.
stopped = JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { settings_watch.stop; license_verifier.stop_background_heartbeat!; schedule_runner.stop; api.stop }))
# A restart asked for on the Settings page: the same binary starts again, with the saved settings.
JoobQUI::Settings::Restart.exec! if JoobQUI::Settings::Restart.requested?
exit 3 unless stopped
