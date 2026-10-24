require "./joobqui"
require "./config/api"
require "./cli"

JoobQUI.boot_checks!
JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }

exit JoobQUI::Cli.run(ARGV) if JoobQUI::Cli.task?(ARGV)

api = JoobQUI.api_server.start
JoobQUI.start JoobQUI.handler_stack(api)
# The server has stopped (SIGINT or SIGTERM): give the leases back so another instance takes over at once, and stop the
# background work that can be stopped.
api.stop
JoobQUI::Leaders.stop_all
