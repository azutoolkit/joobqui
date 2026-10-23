require "./joobqui"
require "./config/api"
require "./cli"

JOOBQ_DB.build

exit JoobQUI::Cli.run(ARGV) if JoobQUI::Cli.task?(ARGV)

JoobQUI.start JoobQUI.handler_stack(JoobQUI.api_server.start)
