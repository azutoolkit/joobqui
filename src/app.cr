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
  STDERR.puts(ex.code == "license_not_connected" ? "ERROR: this server is not connected to JoobQ. Start it without JOOBQUI_SETUP=off and sign in with JoobQ in the setup page." : "ERROR: the saved licence cannot be used (#{ex.code}). Start the server and sign in with JoobQ again in the setup page.")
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

license_settings = license_settings.not_nil!
license_verifier = JoobQUI::Licensing::DeploymentVerifier.current || JoobQUI::Licensing::DeploymentVerifier.new(license_settings)
JoobQUI::Licensing::DeploymentVerifier.current = license_verifier
# What the plan unlocks (audit export, ...) is enabled or disabled by the licence this server verified.
JoobQUI::Api::Entitlements.check = ->(feature : String) { license_verifier.allows?(feature) }
JoobQUI::Api::Entitlements.plan = -> do
  JoobQUI::Api::Entitlements::Plan.new(
    tier: license_verifier.tier,
    features: license_verifier.features,
    sso: license_verifier.sso_allowed?,
    max_users: license_verifier.max_users,
    status: license_verifier.status,
    lapsed: license_verifier.lapsed_to_community?,
    grace_until: license_verifier.grace_until.try(&.to_rfc3339))
end
# A deployment with no stored Pro key checks in before the server builds its Pro objects, so its first start has Pro.
checked_in = license_verifier.first_check_in!
license_verifier.start_background_heartbeat!(first_after: checked_in ? 15.minutes : Time::Span.zero)
JoobQUI::Pro.start_metrics # the alert evaluator and collector, when the first check-in brought the key

api = JoobQUI.api_server.start
# Fire the configured schedules from the web process too, so the shipped deploy/selfhosted.compose.yml (app plus an
# SDK worker, no `--worker`) still runs `schedulers:` and `sdk_schedules:` entries. The Redis tick claim means running
# a runner here as well as in any `--worker` process never doubles a job.
schedule_runner = JoobQUI::Schedules::Runner.default.start
licensed_stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Licensing::SafeRequestLog.new,
  before_console: JoobQUI::Licensing::LicensedGate.new(license_settings, license_verifier))

JoobQUI.start licensed_stack
# The server has stopped (SIGINT or SIGTERM): stop the API's background work, the workflow workers, JoobQ's schedulers and
# queues, then give the leases back so another instance takes over (see JoobQUI::Shutdown). Exit 3 when a step failed or
# ran out of time, like a `--worker` process that had to abandon jobs.
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { license_verifier.stop_background_heartbeat!; schedule_runner.stop; api.stop }))
