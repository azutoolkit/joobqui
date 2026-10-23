require "./joobqui"
require "./config/api"
require "./cli"

JoobQUI.boot_checks!
JoobQUI.migrate!

exit JoobQUI::Cli.run(ARGV) if JoobQUI::Cli.task?(ARGV)

JoobQUI.start JoobQUI.handler_stack(JoobQUI.api_server.start)
