module JoobQUI::Handlers
  # The access log of the self-hosted server: method, status and duration, never the path's query string (it can hold
  # a single sign-on code or a token).
  class SafeRequestLog
    include ::HTTP::Handler

    def call(context : ::HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
    ensure
      ::Log.info { {event: "request", method: context.request.method, status: context.response.status_code, duration_ms: (Time.instant - (started || Time.instant)).total_milliseconds.round(2)}.to_json }
    end
  end

  # What stands in front of the SDK gateway (`/api/v1/sdk/*`): the caller must send `JOOBQUI_SDK_TOKEN` as a bearer
  # token, and an SDK older than `JOOBQUI_SDK_MIN_VERSION` is refused. Every other path, and the public
  # `GET /api/v1/sdk/openapi.json`, passes through untouched. It sits before the console and the API in the stack
  # (`JoobQUI.handler_stack`, *before_console*), so the gateway's caller is known before the API authenticates.
  class SdkGate
    include ::HTTP::Handler

    PREFIX      = "/api/v1/sdk"
    DESCRIPTION = "#{PREFIX}/openapi.json"

    SDK_WARNINGS = Api::SdkVersion::Warner.new
    # Invalid `JOOBQUI_SDK_MIN_VERSION` values already logged (each once; the Warner's pair is {"min", value}).
    BAD_MINIMUMS = Api::SdkVersion::Warner.new

    MESSAGES = {
      "sdk_token_not_configured" => "JOOBQUI_SDK_TOKEN is not configured on this self-hosted instance.",
      "sdk_token_required"       => "A valid Bearer JOOBQUI_SDK_TOKEN is required for /api/v1/sdk/*.",
    }

    # A call the gate does not let through. *details* is sent only when there are any (`sdk_too_old` names versions).
    class Refused < Exception
      getter http_status : Int32
      getter code : String
      getter details : Hash(String, String)?

      def initialize(@http_status : Int32, @code : String, message : String = MESSAGES[code], @details : Hash(String, String)? = nil)
        super(message)
      end
    end

    def call(context : ::HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == PREFIX || path.starts_with?("#{PREFIX}/")
      return call_next(context) if path == DESCRIPTION && context.request.method == "GET"

      begin
        authenticate!(context)
        note_sdk_version(context)
      rescue ex : Refused
        return refuse(context, ex)
      end
      call_next(context)
    end

    private def authenticate!(context : ::HTTP::Server::Context) : Nil
      expected = ::JoobQUI::Settings::Live.value("JOOBQUI_SDK_TOKEN").try(&.strip.presence) || raise Refused.new(503, "sdk_token_not_configured")
      header = context.request.headers["Authorization"]?
      provided = header.try(&.lchop?("Bearer ")).try(&.strip)
      unless provided && provided.bytesize == expected.bytesize && Crypto::Subtle.constant_time_compare(provided.to_slice, expected.to_slice)
        raise Refused.new(401, "sdk_token_required")
      end
      context.principal = Api::Principal.new("sdk-worker", cookie: false, role: Api::Role::Operator, env: true)
    end

    # Names the server's version on every authenticated SDK call, and warns once per (language, version) about an SDK
    # whose MAJOR.MINOR is behind it. An absent or garbled `X-JoobQ-SDK` is served as usual and logs nothing.
    private def note_sdk_version(context : ::HTTP::Server::Context) : Nil
      context.response.headers["X-JoobQ-Server"] = ::JoobQUI::VERSION
      language, version = Api::SdkVersion.parse(context.request.headers[Api::SdkVersion::HEADER]?) || return
      refuse_below_minimum!(language, version)
      return unless Api::SdkVersion.older_minor?(version, ::JoobQUI::VERSION)
      if SDK_WARNINGS.first_time?(language, version)
        Api::Handler::Log.warn { "SDK #{Api.clean(language, 40)} #{Api.clean(version, 40)} is older than the server #{::JoobQUI::VERSION}: upgrade the SDK" }
      elsif SDK_WARNINGS.saturated_announcement?
        Api::Handler::Log.warn { "too many distinct SDK versions seen: further SDK version warnings are suppressed" }
      end
    end

    # With `JOOBQUI_SDK_MIN_VERSION` set to X.Y.Z, refuses an SDK below it (426) before the call reaches the gateway.
    # Unset or not X.Y.Z: nobody is refused, and an invalid value is logged once.
    private def refuse_below_minimum!(language : String, version : String) : Nil
      minimum = ::JoobQUI::Settings::Live.value("JOOBQUI_SDK_MIN_VERSION").try(&.strip.presence) || return
      unless Api::SdkVersion.version?(minimum)
        if BAD_MINIMUMS.first_time?("min", minimum)
          Api::Handler::Log.warn { "JOOBQUI_SDK_MIN_VERSION is not X.Y.Z (#{Api.clean(minimum, 40).inspect}): no SDK is refused" }
        end
        return
      end
      return unless Api::SdkVersion.below?(version, minimum)
      raise Refused.new(426, "sdk_too_old",
        "joobq #{language} #{version} is older than the oldest this server supports (#{minimum}); upgrade to #{::JoobQUI::VERSION} or later",
        {"min" => minimum, "server" => ::JoobQUI::VERSION, "sdk" => version})
    end

    # The API's error envelope, with the code's JQ code and documentation address after it (`Api::ErrorCodes`).
    private def refuse(context : ::HTTP::Server::Context, refusal : Refused) : Nil
      response = context.response
      response.status_code = refusal.http_status
      response.content_type = "application/json"
      response.headers["Cache-Control"] = "no-store"
      JSON.build(response) do |json|
        json.object do
          json.field "error" do
            json.object do
              json.field "code", refusal.code
              Api::ErrorCodes.write(json, refusal.code)
              json.field "message", refusal.message
              refusal.details.try { |details| json.field "details", details }
            end
          end
        end
      end
    end
  end
end
