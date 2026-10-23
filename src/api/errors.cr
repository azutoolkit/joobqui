require "json"

module JoobQUI::Api
  # Raised anywhere in an action; the handler turns it into the JSON error envelope
  # `{ "error": { "code", "message", "details", "request_id" } }`.
  class Error < Exception
    # Not named `status`: Azu's error logger treats any exception with a `status` as an HTTP error.
    getter http_status : Int32
    getter code : String
    getter details : JSON::Any?

    def initialize(@http_status : Int32, @code : String, message : String, @details : JSON::Any? = nil)
      super(message)
    end
  end

  class Unauthenticated < Error
    def initialize(message : String = "Sign in required.")
      super(401, "unauthenticated", message)
    end
  end

  class Forbidden < Error
    def initialize(message : String, code : String = "forbidden")
      super(403, code, message)
    end
  end

  class NotFound < Error
    def initialize(message : String)
      super(404, "not_found", message)
    end
  end

  class MethodNotAllowed < Error
    # The pattern of the route the path matched under another method (for metrics labels).
    getter pattern : String?

    def initialize(allowed : Array(String), @pattern : String? = nil)
      super(405, "method_not_allowed", "Allowed: #{allowed.join(", ")}")
    end
  end

  class Conflict < Error
    def initialize(message : String)
      super(409, "conflict", message)
    end
  end

  class PayloadTooLarge < Error
    def initialize(limit : Int32)
      super(413, "payload_too_large", "Request body is larger than #{limit} bytes.")
    end
  end

  # The request was understood but its content is not acceptable.
  class Invalid < Error
    def initialize(message : String, details : JSON::Any? = nil)
      super(422, "invalid_request", message, details)
    end
  end

  class UpgradeRequired < Error
    def initialize
      super(426, "upgrade_required", "This endpoint is a WebSocket: connect with a WebSocket client.")
    end
  end

  class TooManyRequests < Error
    getter retry_after : Int32

    def initialize(@retry_after : Int32)
      super(429, "rate_limited", "Too many attempts. Try again in #{@retry_after} second#{@retry_after == 1 ? "" : "s"}.")
    end
  end

  class Unavailable < Error
    def initialize(message : String)
      super(503, "unavailable", message)
    end
  end
end
