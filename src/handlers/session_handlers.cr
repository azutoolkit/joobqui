module JoobQUI
  module Handlers
    # Concrete (non-generic) subclasses of the generic Session handlers.
    #
    # Crystal's virtual dispatch in HTTP::Handler#call_next does not include
    # generic type instantiations (e.g., Session::AuthenticationHandler(T)) in
    # the generated dispatch table, producing a SIGTRAP on the first request.
    # Using a concrete subclass gives Crystal a real non-generic type to put
    # in the vtable so that call_next can dispatch correctly.

    class Authentication < Session::AuthenticationHandler(JoobQUI::UserSession)
      def initialize(session : Session::CookieStore(JoobQUI::UserSession), signin_path : String, whitelist : Regex)
        super(session: session, signin_path: signin_path, whitelist: whitelist)
      end
    end

    # Writes the session cookies only when they need to change. A response used to carry the session
    # state its request began with, so one that finished after a sign-in (or sign-out) put the old
    # state back in the browser: the console's own WebSocket retries and asset requests did exactly that.
    class SessionManager < Session::SessionHandler(JoobQUI::UserSession)
      def initialize(session : Session::CookieStore(JoobQUI::UserSession))
        super(session)
      end

      def call(context : HTTP::Server::Context)
        load_session(context)
        return unavailable(context) unless sign_out_revoked
        before = @session.current_session.to_json
        call_next(context)
        save_session(context) if save?(context, before)
      ensure
        @session.release
      end

      # A cookie from a session that was signed out is still a valid signed cookie: treat it as no session.
      # False when that could not be checked.
      private def sign_out_revoked : Bool
        current = @session.current_session
        @session.create if current.authenticated? && SessionRevocations.revoked?(current.session_id, current.user_id, current.signed_in_at)
        true
      rescue ex : ::Redis::Error
        Log.error(exception: ex) { "Could not check whether the session was signed out" }
        false
      end

      # Not knowing is not the same as signed out: answer 503 and leave the user's cookies alone, so the next
      # request, once Redis is back, finds the session intact.
      private def unavailable(context : HTTP::Server::Context) : Nil
        context.response.respond_with_status(:service_unavailable, "Could not verify the session, try again.")
      end

      # The client needs cookies when it has none for this session, the session changed, or a flash
      # message was consumed (the stored copy would show it again).
      private def save?(context : HTTP::Server::Context, before : String) : Bool
        current = @session.current_session
        cookies = context.request.cookies
        cookies[@session.session_key]?.try(&.value) != current.session_id ||
          !cookies[@session.data_key]? ||
          !@session.flash.now.empty? ||
          current.to_json != before
      end
    end
  end
end

# Ensure Crystal's type graph binds Session::Store(UserSession)+ to CookieStore(UserSession)
# even in isolated specs that require src/joobqui.cr without calling JoobQUI.handler_stack.
if false
  JoobQUI::Handlers::SessionManager.new(JoobQUI.session)
  JoobQUI::Handlers::Authentication.new(JoobQUI.session, "/ui/login", JoobQUI::SESSION_WHITELIST_REGEX)
end
