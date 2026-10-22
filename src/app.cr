require "./joobqui"
require "./config/api"

JOOBQ_DB.build

JoobQUI.start JoobQUI.handler_stack(JoobQUI.api_server.start)
