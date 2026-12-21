module JoobQUI
  # How long a session lasts (`JOOBQUI_SESSION_TTL_MINUTES`): an hour unless told otherwise, and never less than 5
  # minutes or more than a day, whatever the value says. A value that is not a number is the default.
  def self.session_timeout(value : String? = ENV["JOOBQUI_SESSION_TTL_MINUTES"]?) : Time::Span
    minutes = value.try(&.strip.to_i?) || 60
    minutes.clamp(5, 1440).minutes
  end
end

# An idle timeout (a lifetime that every request starts again) is not offered: the live stream keeps the expiry it saw
# when it opened, so it would close under an active user. The lifetime above is counted from sign-in.
if ENV["JOOBQUI_SESSION_IDLE"]?.try(&.strip.presence)
  Log.for("joobqui").warn { "JOOBQUI_SESSION_IDLE is not supported and is ignored; sessions end JOOBQUI_SESSION_TTL_MINUTES after sign-in" }
end

Session.use_store(Session::CookieStore(JoobQUI::UserSession))

Session.configure do |c|
  c.timeout = JoobQUI.session_timeout
  # The web process of the self-hosted binary generates one on its data volume when it has none (src/self_hosted.cr);
  # a task started before it ever ran, or away from that volume, has none to read.
  c.secret = ENV["SESSION_SECRET"]?.presence || abort("ERROR: SESSION_SECRET is not set. Start the server once with its " \
                                                      "data volume (JOOBQUI_DATA_DIR) so it generates one there, or set " \
                                                      "SESSION_SECRET (openssl rand -hex 32) to the server's own value.")
  c.session_key = "joobqui.session"
  c.store = Session::CookieStore(JoobQUI::UserSession).new
  # A session id is never logged whole (the first 8 characters tell two sessions apart), and the per-request lines
  # are debug: at info they filled the log with one line for every request.
  c.on_started = ->(sid : String, _data : Session::Base) { JoobQUI.log.debug { "Session started - #{sid[0, 8]}" } }
  c.on_deleted = ->(sid : String, data : Session::Base) {
    JoobQUI.log.info { "Session Revoke - #{sid[0, 8]}" }
    JoobQUI::SessionRevocations.revoke(sid, data.expires_at) if data.authenticated? # a blank session has nothing to revoke
  }
  c.on_loaded = ->(sid : String, _data : Session::Base) { JoobQUI.log.debug { "Session loaded - #{sid[0, 8]}" } }
  c.on_client = ->(sid : String, _data : Session::Base) { JoobQUI.log.debug { "Session client - #{sid[0, 8]}" } }
end
