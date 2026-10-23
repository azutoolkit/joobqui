module JoobQUI::Api::Resources
  # What this server can do; the console shows an explanation instead of a broken page for `false`.
  class Capabilities
    VERSION = 1

    def initialize(@features : Hash(String, Bool), @versions : Hash(String, String), @sign_up : SignUp)
    end

    def routes(router : Router) : Nil
      router.get("/capabilities") { |_| Response.ok(document) }
    end

    private def document
      {
        api_version: VERSION,
        versions:    @versions,
        features:    @features,
        sign_up:     @sign_up.wire, # "open", "invite" or "closed": the sign-in page shows or hides its link
        limits:      {max_page: MAX_PAGE, max_payload_bytes: MAX_BODY_BYTES},
      }
    end
  end
end
