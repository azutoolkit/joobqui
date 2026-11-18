# The API raises Azu's own errors. Azu renders what is raised, as the JSON envelope
# `{ "error": { "code", "message", "details", "request_id" } }` that the console reads (`error_format = Envelope`, set
# below), with the protocol headers each class knows (`Allow`, `Retry-After`).
Azu::CONFIG.error_format = Azu::ErrorFormat::Envelope

class Azu::Response::Error
  # The status as a number, which the audit rows and the metrics use.
  def http_status : Int32
    status_code
  end
end

module JoobQUI::Api
  # What to rescue: every error Azu can render.
  alias Error = Azu::Response::Error

  # An Azu error keeps its message in `detail` and gives the exception a fixed title; what a caller of the API reads
  # (and what a log line shows) is the message the raising code wrote.
  module ClientMessage
    def message : String?
      detail
    end
  end

  # An error with a status and a code of the API's own (`history_too_large`, `build_in_use`, ...), for the answers
  # that have no class of their own.
  def self.error(status : Int32, code : String, message : String, details : JSON::Any? = nil) : Error
    Error.new(message, HTTP::Status.from_value?(status) || HTTP::Status::INTERNAL_SERVER_ERROR, [] of String, code: code, details: details, detail: message)
  end

  class Unauthenticated < Azu::Response::AuthenticationError
    include ClientMessage

    def initialize(message : String = "Sign in required.")
      super(message, code: "unauthenticated", www_authenticate: nil)
    end
  end

  class Forbidden < Azu::Response::AuthorizationError
    include ClientMessage

    def initialize(message : String, code : String = "forbidden")
      super(message, code: code)
    end
  end

  class NotFound < Azu::Response::NotFound
    include ClientMessage

    def initialize(message : String)
      super("", message: message)
    end
  end

  class MethodNotAllowed < Azu::Response::MethodNotAllowed
    include ClientMessage

    # The pattern of the route the path matched under another method (for metrics labels).
    getter pattern : String?

    def initialize(allowed : Array(String), @pattern : String? = nil)
      super(allowed, "Allowed: #{allowed.join(", ")}", code: "method_not_allowed")
    end
  end

  class Conflict < Azu::Response::Conflict
    include ClientMessage

    def initialize(message : String)
      super(message, code: "conflict")
    end
  end

  class PayloadTooLarge < Azu::Response::PayloadTooLarge
    include ClientMessage

    def initialize(limit : Int32)
      super("Request body is larger than #{limit} bytes.", code: "payload_too_large")
    end
  end

  # The request was understood but its content is not acceptable.
  class Invalid < Azu::Response::ValidationError
    include ClientMessage

    def initialize(message : String, details : JSON::Any? = nil)
      super(message, code: "invalid_request", details: details)
    end
  end

  # 422 for a Pro batch member with a `unique_key`: a deduplicated member would never finish, so its batch never would.
  class BatchMemberUnique < Azu::Response::ValidationError
    include ClientMessage

    def initialize(message : String)
      super(message, code: "batch_member_unique")
    end
  end

  class UpgradeRequired < Azu::Response::UpgradeRequired
    include ClientMessage

    def initialize
      super("This endpoint is a WebSocket: connect with a WebSocket client.", code: "upgrade_required")
    end
  end

  class TooManyRequests < Azu::Response::RateLimitError
    include ClientMessage

    def initialize(retry_after : Int32)
      super(retry_after, message: "Too many attempts. Try again in #{retry_after} second#{retry_after == 1 ? "" : "s"}.", code: "rate_limited")
    end

    # Always set here, where Azu's error may have none.
    def retry_after : Int32
      super.not_nil!
    end
  end

  class Unavailable < Azu::Response::ServiceUnavailable
    include ClientMessage

    def initialize(message : String)
      super(message, code: "unavailable")
    end
  end

  # 402 Payment Required: the call drives a JoobQ Pro feature (the workflow engine, workflow schedules, ...) but the
  # deployment has no valid Pro licence. Core keeps working; only the Pro-backed routes answer this. A key is set on
  # the deployment (`JOOBQ_PRO_LICENSE`, or minted by the portal); see the SDKs "Pro features" docs.
  class ProRequired < Azu::Response::Error
    include ClientMessage

    DEFAULT = "This feature needs a JoobQ Pro licence. This deployment has no valid Pro key, so Pro features are unavailable. Get a key at https://app.joobq.io"

    def initialize(message : String = DEFAULT)
      super("Payment Required", HTTP::Status::PAYMENT_REQUIRED, [] of String, code: "pro_required", detail: message)
    end
  end
end
