require "session"

Session.configure do |c|
  c.timeout = 1.hour
  c.secret = ENV["SESSION_SECRET"]
  c.session_key = "joobqui.session"
  c.provider = Session::CookieStore(JoobQUI::UserSession).provider
  c.on_started = ->(sid : String, data : Session::Databag) { JoobQUI.log.info { "Session started - #{sid}" } }
  c.on_deleted = ->(sid : String, data : Session::Databag) {  JoobQUI.log.info { "Session Revoke - #{sid}" } }
end
