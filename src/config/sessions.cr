require "session"
require "../models/user_session.cr"

Session.use_store(Session::CookieStore(JoobQUI::UserSession))

Session.configure do |c|
  c.timeout = 1.hour
  c.secret = ENV["SESSION_SECRET"]
  c.session_key = "joobqui.session"
  c.store = Session::CookieStore(JoobQUI::UserSession).new
  c.on_started = ->(sid : String, _data : Session::Base) { JoobQUI.log.info { "Session started - #{sid}" } }
  c.on_deleted = ->(sid : String, data : Session::Base) {
    JoobQUI.log.info { "Session Revoke - #{sid}" }
    JoobQUI::SessionRevocations.revoke(sid, data.expires_at) if data.authenticated? # a blank session has nothing to revoke
  }
  c.on_loaded = ->(sid : String, _data : Session::Base) { JoobQUI.log.info { "Session loaded - #{sid}" } }
  c.on_client = ->(sid : String, _data : Session::Base) { JoobQUI.log.info { "Session client - #{sid}" } }
end
