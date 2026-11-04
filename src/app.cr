require "./joobqui"
require "./demo_worker"

if ARGV.includes?("--demo-worker")
  JoobQUI::DemoWorker.run
  exit 0
end

if ARGV == ["doctor"]
  exit JoobQUI::Cli.doctor(STDOUT, STDERR)
end

license_settings = (JoobQUI::Cli.task?(ARGV) || ARGV == ["migrate"]) ? (JoobQUI::Licensing::Settings.from_env rescue nil) : JoobQUI::Licensing::Settings.from_env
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
license_verifier.start_background_heartbeat!

api = JoobQUI.api_server.start
licensed_stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Licensing::SafeRequestLog.new,
  before_console: JoobQUI::Licensing::LicensedGate.new(license_settings, license_verifier))

JoobQUI.start licensed_stack
# The server has stopped (SIGINT or SIGTERM): stop the API's background work, the workflow workers, JoobQ's schedulers and
# queues, then give the leases back so another instance takes over (see JoobQUI::Shutdown). Exit 3 when a step failed or
# ran out of time, like a `--worker` process that had to abandon jobs.
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { license_verifier.stop_background_heartbeat!; api.stop }))
