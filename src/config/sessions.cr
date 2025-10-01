require "session"
require "../models/user_session.cr"

Session.configure do |c|
  c.timeout = 1.hour
  c.secret = ENV["SESSION_SECRET"]
  c.session_key = "joobqui.session"
  c.provider = Session::CookieStore(JoobQUI::UserSession).provider
  c.on_started = ->(sid : String, _data : Session::SessionData) { JoobQUI.log.info { "Session started - #{sid}" } }
  c.on_deleted = ->(sid : String, _data : Session::SessionData) { JoobQUI.log.info { "Session Revoke - #{sid}" } }
  c.on_loaded = ->(sid : String, _data : Session::SessionData) { JoobQUI.log.info { "Session loaded - #{sid}" } }
  c.on_client = ->(sid : String, _data : Session::SessionData) { JoobQUI.log.info { "Session client - #{sid}" } }
end
