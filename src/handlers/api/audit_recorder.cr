module JoobQUI::Api
  class Handler
    # Every state-changing call is recorded: who (the principal, or the name a sign-in tried), what, and how it ended.
    # Reads are not. Bodies and query strings never reach the log. Writing is `AuditLog#record`, which logs a failure
    # and carries on; the few actions that must not happen unrecorded write an intent row first (`intent_for`).
    #
    # Strangers cannot grow the log without limit: a call from nobody (a failed sign-in, a sign-up) is recorded for at
    # most `AuditThrottle::LIMIT` a minute per client, then one `audit.rate_limited` row says so; throttled (429)
    # attempts are not recorded at all. Calls by signed-in callers are never throttled.
    class AuditRecorder
      include HTTP::Handler

      def initialize(@audit : AuditLog, @audit_throttle : AuditThrottle)
      end

      def call(context : HTTP::Server::Context) : Nil
        context.joobqui_audit = self
        call_next(context)
        record(context)
      end

      # The callback a `critical` audit note runs before its action: the row is written as `pending`, and if it cannot be
      # written the action is refused (503) and nothing changed.
      def intent_for(context : HTTP::Server::Context) : AuditNote -> Nil
        ->(note : AuditNote) { intent(context, note) }
      end

      private def record(context : HTTP::Server::Context) : Nil
        method = context.request.method
        subpath = Handler.path(context)
        # The live feed and high-frequency SDK worker transport calls (poll, heartbeat, complete, fail, register)
        # are data-plane transport, not operator management mutations: leave them out of the audit log.
        return if method == "GET" && subpath == "/stream"
        return if subpath.starts_with?("/sdk/tasks") || subpath.starts_with?("/sdk/workers")

        note = context.joobqui_api_request.try(&.note)
        # Reads are not recorded, unless the route named itself: the single sign-on callback is a GET that signs someone in.
        return if Handler::SAFE.includes?(method) && note.nil?

        principal = Handler.principal(context)
        status = context.response.status_code
        return if (principal.nil? && note.nil?) || status == 429

        outcome = note.try(&.outcome) || (status < 400 ? "success" : (status == 403 ? "denied" : "failure"))
        if principal.nil? && outcome != "success"
          client = Request.new(context, {} of String => String).client
          case @audit_throttle.admit(client)
          in .drop? then return
          in .over?
            @audit.record("system", "", client, "audit.rate_limited", client, "more than #{AuditThrottle::LIMIT} unauthenticated events a minute", "failure", Handler.request_id(context))
            return
          in .allow?
          end
        end
        @audit.record(event(context, note, outcome))
      rescue ex
        Handler::Log.error(exception: ex) { "AUDIT EVENT LOST: could not describe #{context.request.method} #{Api.clean(context.request.path, 200)} (request #{Handler.request_id(context)})" }
      end

      private def event(context : HTTP::Server::Context, note : AuditNote?, outcome : String) : AuditEvent
        principal = Handler.principal(context)
        actor = note.try(&.actor) || principal.try(&.name) || "anonymous"
        actor = "attempt:#{actor}" if principal.nil? && !(note.try(&.verified?))
        role = note.try(&.role) || principal.try(&.role)
        AuditEvent.new(0_i64, Time.utc.to_unix_ms, actor, role.try(&.wire) || "", Request.new(context, {} of String => String).client,
          note.try(&.action) || "#{context.request.method} #{Handler.path(context)}", note.try(&.target) || Handler.path(context), note.try(&.detail), outcome, Handler.request_id(context))
      end

      private def intent(context : HTTP::Server::Context, note : AuditNote) : Nil
        @audit.write(AuditLog.sanitize(event(context, note, "pending")))
      rescue ex
        Handler::Log.error(exception: ex) { "AUDIT EVENT LOST: refusing #{note.action} because its intent could not be recorded (request #{Handler.request_id(context)})" }
        raise Unavailable.new("The audit log is not answering, so this was not done. Try again.")
      end
    end
  end
end

class HTTP::Server::Context
  # The audit recorder of this call: it hands the action its intent callback (see `Api::Calls.open`).
  property joobqui_audit : JoobQUI::Api::Handler::AuditRecorder?
end
