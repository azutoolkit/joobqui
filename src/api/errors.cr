require "json"

module JoobQUI::Api
  # Raised anywhere in an action. It is an Azu error, so Azu renders it wherever it is caught (the endpoint's own
  # `rescue`, the `Rescuer`), and what it writes is the JSON error envelope
  # `{ "error": { "code", "message", "details", "request_id" } }` that the console reads.
  class Error < Azu::Response::Error
    # Azu's `status` is an `HTTP::Status`; this is the number, which the envelope and the metrics use.
    getter http_status : Int32
    getter code : String
    getter details : JSON::Any?

    def initialize(@http_status : Int32, code : String, message : String, details : JSON::Any? = nil)
      super(message, HTTP::Status.from_value?(@http_status) || HTTP::Status::INTERNAL_SERVER_ERROR, [] of String)
      # After `super`: Azu's constructor sets a `code` from the status (403 => "forbidden") and would replace ours.
      @code = code
      @details = details
    end

    # Azu calls this to write an error, from the endpoint's `rescue` or the `Rescuer`.
    def to_s(context : HTTP::Server::Context) : Nil
      write_envelope(context, context.response.headers["X-Request-Id"]? || Azu::RequestContext.current?.try(&.request_id) || "")
    end

    def write_envelope(context : HTTP::Server::Context, request_id : String) : Nil
      context.response.status_code = http_status
      context.response.content_type = "application/json"
      decorate(context.response.headers)
      context.response.print({error: {code: code, message: message, details: details, request_id: request_id}}.to_json)
    end

    # Headers this kind of error adds (`Allow` for a 405, `Retry-After` for a 429).
    def decorate(headers : HTTP::Headers) : Nil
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

    def decorate(headers : HTTP::Headers) : Nil
      headers["Allow"] = message.to_s.sub("Allowed: ", "")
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

    def decorate(headers : HTTP::Headers) : Nil
      headers["Retry-After"] = retry_after.to_s
    end
  end

  class Unavailable < Error
    def initialize(message : String)
      super(503, "unavailable", message)
    end
  end
end
