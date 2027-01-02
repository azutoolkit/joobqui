require "./joobqui"
require "./demo_worker"

if ARGV.includes?("--demo-worker")
  JoobQUI::DemoWorker.run
  exit 0
end

if ARGV == ["doctor"]
  exit JoobQUI::Cli.doctor(STDOUT, STDERR)
end

JoobQUI.database_missing(ARGV).try do |problem|
  STDERR.puts "ERROR: #{problem}"
  exit 1
end
JoobQUI.boot_checks!
if JoobQUI.database_configured?
  JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }
end

if ARGV == ["migrate"]
  puts "Database migrations complete."
  exit 0
end

exit JoobQUI::Cli.run(ARGV) if JoobQUI::Cli.task?(ARGV)
JoobQUI::KeyspaceCheck.run # a Redis from before JoobQ 0.8 reads as empty: say so in the log

# The Settings page (admins, console sessions): saved settings, connection tests, the restart.
settings_admin = JoobQUI::Settings.self_hosted
# Settings → Workers: join tokens, and the bundle a `--worker` started elsewhere with one fetches (needs PostgreSQL).
worker_join = if JoobQUI.database_configured?
                JoobQUI::Api::WorkerJoin::Setup.new(JoobQUI::WorkerJoinTokenRepository.new,
                  -> { JoobQUI::Settings.worker_bundle(settings_admin) }, Azu::CONFIG.tls?)
              end
api = JoobQUI.api_server(settings: settings_admin, worker_join: worker_join).start
settings_watch = JoobQUI::Settings.watch_live(settings_admin)
# Fire the configured schedules from the web process too, so the shipped deploy/selfhosted.compose.yml (app plus an
# SDK worker, no `--worker`) still runs `schedulers:` and `sdk_schedules:` entries. The Redis tick claim means running
# a runner here as well as in any `--worker` process never doubles a job.
schedule_runner = JoobQUI::Schedules::Runner.default.start
# The access log without query strings, and the SDK gateway's token check before the console and the API.
stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Handlers::SafeRequestLog.new,
  before_console: JoobQUI::Handlers::SdkGate.new,
  probes: JoobQUI::Handlers::Probes.default)

# Who looks through the remote dashboard is written down before it opens. `start` opens its listener: only the server has one.
JoobQUI::DashboardSessions.install(Azu::CONFIG, JoobQUI.database_configured? ? JoobQUI::AuditStore.new : JoobQUI::RedisAuditStore.new)
api.retention.try { |retention| JoobQUI::DashboardTasks.define(Azu::App.default.tasks, retention) }
Azu::CQL.attach { JOOBQ_DB } if Azu::CONFIG.remote_dashboard.enabled?

JoobQUI.start stack
# The server has stopped (SIGINT or SIGTERM): stop the API's background work, the workflow workers, JoobQ's schedulers and
# queues, then give the leases back so another instance takes over (see JoobQUI::Shutdown). Exit 3 when a step failed or
# ran out of time, like a `--worker` process that had to abandon jobs.
stopped = JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { settings_watch.stop; schedule_runner.stop; api.stop }))
# A restart asked for on the Settings page: the same binary starts again, with the saved settings.
JoobQUI::Settings::Restart.exec! if JoobQUI::Settings::Restart.requested?
exit 3 unless stopped
