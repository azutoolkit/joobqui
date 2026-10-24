require "./joobqui"
require "./config/api"
require "./cli"

JoobQUI.boot_checks!
JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }

exit JoobQUI::Cli.run(ARGV) if JoobQUI::Cli.task?(ARGV)

api = JoobQUI.api_server.start
JoobQUI.start JoobQUI.handler_stack(api)
# The server has stopped (SIGINT or SIGTERM): stop the API's background work, the workflow workers, JoobQ's schedulers and
# queues, then give the leases back so another instance takes over (see JoobQUI::Shutdown). Exit 3 when a step failed or
# ran out of time, like a `--worker` process that had to abandon jobs.
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { api.stop }))
