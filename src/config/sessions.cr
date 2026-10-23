require "session"
require "../models/user_session.cr"

module JoobQUI
  # How long a session lasts (`JOOBQUI_SESSION_TTL_MINUTES`): an hour unless told otherwise, and never less than 5
  # minutes or more than a day, whatever the value says. A value that is not a number is the default.
  def self.session_timeout(value : String? = ENV["JOOBQUI_SESSION_TTL_MINUTES"]?) : Time::Span
    minutes = value.try(&.strip.to_i?) || 60
    minutes.clamp(5, 1440).minutes
  end

  # `JOOBQUI_SESSION_IDLE=true` makes the lifetime an idle timeout instead: every request starts it again, so a
  # session ends after that long without use rather than that long after sign-in.
  def self.session_sliding?(value : String? = ENV["JOOBQUI_SESSION_IDLE"]?) : Bool
    {"true", "1", "yes", "on"}.includes?(value.try(&.strip.downcase))
  end
end

Session.use_store(Session::CookieStore(JoobQUI::UserSession))

Session.configure do |c|
  c.timeout = JoobQUI.session_timeout
  c.sliding_expiration = JoobQUI.session_sliding?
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
