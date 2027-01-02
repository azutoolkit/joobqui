module JoobQUI
  # Writes down who looks at this server through Azu's remote dashboard (`azu/dev/remote`), which is off unless
  # `REMOTE_DASHBOARD_PEOPLE` lists somebody, and what they change where `REMOTE_DASHBOARD_EDIT` allows it. Azu calls this before it
  # shows or changes anything, and does neither when it raises.
  class DashboardSessions
    alias Event = Azu::Instrumentation::AuditEvent

    # Called once the saved settings are in the environment (the public address may be one of them). While the dashboard is
    # off Azu is not asked for audit events at all: it would make one for every write request.
    def self.install(config : Azu::Configuration, log : Api::AuditLog) : Nil
      dashboard = config.remote_dashboard
      return unless dashboard.enabled?
      # the deployment is the address people know, and `azu connect joobqui` finds it
      dashboard.url = address if dashboard.url.empty?
      dashboard.app_name = "JoobQUI" unless ENV["REMOTE_DASHBOARD_APP"]?.presence
      sessions = new(log)
      config.on_audit { |event| sessions.record(event) }
    end

    # The public address, else the one the host gave this service, as Render does.
    private def self.address : String
      (ENV["JOOBQUI_PUBLIC_URL"]?.presence || ENV["RENDER_EXTERNAL_URL"]?).to_s.strip.rstrip('/')
    end

    def initialize(@log : Api::AuditLog)
    end

    def record(event : Event) : Nil
      case event.action
      when "dashboard.session_start" then started(event)
      when "dashboard.session_end"   then ended(event)
      when "dashboard.change"        then changing(event)
      when "dashboard.change_result" then changed(event)
      end
    end

    private def started(event : Event) : Nil
      said = event.details
      person, approver = said["person_key"], said["approver_key"]
      # Azu names people who needed no approval as their own approver
      agreed = person == approver ? "without an approval" : "approved by #{said["approver"]} with #{approver}"
      write(event, "dashboard.open", "#{person}, #{agreed}", [said["ticket"]?, said["reason"]].compact.join(": "))
    end

    # A visit that is over is over, whether or not that can be written.
    private def ended(event : Event) : Nil
      report(event, "dashboard.close", "", event.error_code)
    end

    # Before the change is made.
    private def changing(event : Event) : Nil
      said = event.details
      write(event, "dashboard.change", said["what"], "#{said["kind"]}, signed by #{said["signed_by"]} with #{said["signed_key"]} (#{said["change"]})", "pending")
    end

    private def changed(event : Event) : Nil
      report(event, "dashboard.change_result", event.details["what"], [event.details["change"], event.error_code].compact.join(": "),
        event.outcome.succeeded? ? "success" : "failure")
    end

    # Of something that has happened: that it cannot be written undoes nothing.
    private def report(event : Event, action : String, target : String, detail : String?, outcome : String = "success") : Nil
      write(event, action, target, detail, outcome)
    rescue ex
      Api::AuditLog::LOG.error(exception: ex) { "AUDIT EVENT LOST: could not write #{action} of #{event.request_id}" }
    end

    # People are named in `REMOTE_DASHBOARD_PEOPLE`, which need not be somebody with an account here. The request id is that of
    # the visit, the same when it opens and when it ends.
    private def write(event : Event, action : String, target : String, detail : String?, outcome : String = "success") : Nil
      actor = "dashboard:#{event.principal.try(&.id)}"
      @log.write(Api::AuditLog.sanitize(Api::AuditEvent.new(0_i64, Time.utc.to_unix_ms, actor, "", event.client_address || "local",
        action, target, detail, outcome, event.request_id.to_s)))
    end
  end
end
