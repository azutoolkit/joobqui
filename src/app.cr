require "./joobqui"

JOOBQ_DB.build

JoobQUI.start [
  JoobQUI::Handler::Rescuer.new,
  JoobQUI::Handler::Logger.new,
  JoobQUI::Handlers::SecurityHeaders.new,
  JoobQUI::Handlers::StripeWebhook.new,
  Session::AuthenticationHandler.new(
    session: JoobQUI.session,
    signin_path: "/sessions/new",
    whitelist: JoobQUI::SESSION_WHITELIST_REGEX),
  Session::SessionHandler.new(JoobQUI.session),
  JoobQ::APIHandler.new,
]
