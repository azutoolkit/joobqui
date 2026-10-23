module JoobQUI::Api::Resources
  # What this server can do; the console shows an explanation instead of a broken page for `false`.
  class Capabilities
    VERSION = 1

    def initialize(@features : Hash(String, Bool), @versions : Hash(String, String), @sign_up : SignUp, @sso : Sso::Info = Sso::Info.off)
    end

    def routes(router : Router) : Nil
      router.get("/capabilities", summary: "What this server can do and its limits", returns: OpenApi.raw({
        type: "object", required: ["api_version", "versions", "features", "sign_up", "sso", "limits"],
        properties: {
          api_version: {type: "integer"}, versions: {type: "object", additionalProperties: {type: "string"}},
          features: {type: "object", additionalProperties: {type: "boolean"}},
          sign_up: {type: "string", enum: ["open", "invite", "closed"]},
          sso: {type: "object", required: ["enabled", "name", "only"], properties: {enabled: {type: "boolean"}, name: {type: "string"}, only: {type: "boolean"}}},
          limits: {type: "object", properties: {max_page: {type: "integer"}, max_payload_bytes: {type: "integer"}}},
        },
      })) { |_| Response.ok(document) }
    end

    private def document
      {
        api_version: VERSION,
        versions:    @versions,
        features:    @features,
        sign_up:     @sign_up.wire, # "open", "invite" or "closed": the sign-in page shows or hides its link
        sso:         @sso,          # the sign-in page shows "Sign in with <name>" when enabled; `only` closes password sign-in to non-admins
        limits:      {max_page: MAX_PAGE, max_payload_bytes: MAX_BODY_BYTES},
      }
    end
  end
end
