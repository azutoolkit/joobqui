require "./joobqui"

JOOBQ_DB.build

JoobQUI.start [
  JoobQUI::Handler::Rescuer.new,
  JoobQUI::Handler::Logger.new,
  JoobQUI::Handlers::SecurityHeaders.new,
  JoobQUI::Handlers::StripeWebhook.new,
  JoobQUI::Handlers::Authentication.new(
    session: JoobQUI.session,
    signin_path: "/sessions/new",
    whitelist: JoobQUI::SESSION_WHITELIST_REGEX),
  JoobQUI::Handlers::SessionManager.new(JoobQUI.session),
  JoobQ::APIHandler.new,
]
