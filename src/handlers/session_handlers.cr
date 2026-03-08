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

    class SessionManager < Session::SessionHandler(JoobQUI::UserSession)
      def initialize(session : Session::CookieStore(JoobQUI::UserSession))
        super(session)
      end
    end
  end
end
