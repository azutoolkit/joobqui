module JoobQUI::Api::Resources
  # What this server can do; the console shows an explanation instead of a broken page for `false`.
  class Capabilities
    VERSION = 1

    struct Limits
      include JSON::Serializable

      getter max_page : Int32
      getter max_payload_bytes : Int32

      def initialize(@max_page : Int32, @max_payload_bytes : Int32)
      end
    end

    # The answer of `GET /capabilities`; the fields are written in this order.
    struct Document
      include JSON::Serializable

      getter api_version : Int32
      getter versions : Hash(String, String)
      getter features : Hash(String, Bool)
      getter sign_up : String
      getter sso : Sso::Info
      getter limits : Limits
      # The plan in force, present when the server has a licence: what it unlocks, and whether it has lapsed.
      getter plan : Entitlements::Plan?

      def initialize(@api_version : Int32, @versions : Hash(String, String), @features : Hash(String, Bool), @sign_up : String,
                     @sso : Sso::Info, @limits : Limits, @plan : Entitlements::Plan? = nil)
      end
    end

    def initialize(@features : Hash(String, Bool), @versions : Hash(String, String), @sign_up : SignUp, @sso : Sso::Info = Sso::Info.off)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Capabilities::ShowEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def document : Document
      Document.new(
        api_version: VERSION,
        versions: @versions,
        features: @features,
        sign_up: @sign_up.wire, # "open", "invite" or "closed": the sign-in page shows or hides its link
        sso: @sso,              # the sign-in page shows "Sign in with <name>" when enabled; `only` closes password sign-in to non-admins
        limits: Limits.new(MAX_PAGE, MAX_BODY_BYTES),
        plan: Entitlements.current_plan, # read at each request, not frozen at start
      )
    end
  end
end
