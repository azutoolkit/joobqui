require "./joobqui"
require "./config/api"

JOOBQ_DB.build

api = JoobQUI.api_server.start

JoobQUI.start [
  JoobQUI::Handler::Rescuer.new,
  JoobQUI::Handler::Logger.new,
  JoobQUI::Handlers::SecurityHeaders.new,
  # Before the session handlers: they rewrite the session cookies on every response, so a slow asset
  # response arriving after a sign-in would put the signed-out cookie back.
  JoobQUI::Api::StaticUi.new(ENV.fetch("JOOBQUI_UI_DIR", "public/ui")),
  JoobQUI::Handlers::StripeWebhook.new,
  JoobQUI::Handlers::Authentication.new(
    session: JoobQUI.session,
    signin_path: "/sessions/new",
    whitelist: JoobQUI::SESSION_WHITELIST_REGEX),
  JoobQUI::Handlers::SessionManager.new(JoobQUI.session),
  api.handler,
  JoobQ::APIHandler.new,
]
