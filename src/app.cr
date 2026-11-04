require "./joobqui"

license_settings = (JoobQUI::Cli.task?(ARGV) || ARGV == ["migrate"]) ? nil : JoobQUI::Licensing::Settings.from_env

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
license_identity = JoobQUI::Licensing::SaaSIdentity.new(license_settings, JoobQUI::Licensing::SaaSHTTP.new(license_settings))
license_auth = JoobQUI::Licensing::LicensedAuthenticator.new(license_identity)
api = JoobQUI.api_server(license_auth, shared_saas_identity: true).start
licensed_stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Licensing::SafeRequestLog.new,
  before_console: JoobQUI::Licensing::LicensedGate.new(license_settings, license_identity, license_auth))

JoobQUI.start licensed_stack
# The server has stopped (SIGINT or SIGTERM): stop the API's background work, the workflow workers, JoobQ's schedulers and
# queues, then give the leases back so another instance takes over (see JoobQUI::Shutdown). Exit 3 when a step failed or
# ran out of time, like a `--worker` process that had to abandon jobs.
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { api.stop }))
