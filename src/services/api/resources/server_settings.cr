module JoobQUI::Api::Resources
  # The Settings page of the self-hosted server: the catalogue of settings with where each value comes from, partial
  # updates (connections tested first), connection tests, the restart, and the Licence card (disconnect, reconnect by
  # device code). Admins only, from a console session; every change is audited, critically for access, security,
  # connections and the licence. No answer ever holds a secret's value.
  class ServerSettings
    # Connection tests per client and minute (each instance counts its own).
    TESTS_PER_MINUTE = 10

    # The audit-streaming settings: Enterprise only (`enterprise`, read on each call).
    SIEM_NAMES = %w[JOOBQUI_SIEM_TOKEN JOOBQUI_SIEM_URL]

    # The codes a refusal from the JoobQ portal (or from this server's check of what the portal sent) keeps in the
    # answer: each has its own entry in errors/codes.json. Any other portal code, such as the portal's `rate_limited`
    # or `not_found`, would read as the API's code of the same name, so it is answered as license_service_unavailable
    # (the message, which says what the portal answered, is kept).
    PORTAL_CODES = Set{
      "license_service_unavailable", "invalid_license_configuration", "untrusted_license_signer", "license_origin_mismatch",
      "signature_clock_skew", "deployment_already_connected", "installation_key_required", "installation_key_mismatch",
      "deployment_disabled",
    }

    def initialize(@admin : ::JoobQUI::Settings::Admin, @audit : AuditLog = NoAuditLog.new, @enterprise : -> Bool = -> { false })
    end

    # A change naming a SIEM setting needs an Enterprise licence, except clearing both (a downgraded server can still
    # stop streaming).
    private def require_enterprise(changes : Hash(String, JSON::Any)) : Nil
      named = changes.keys & SIEM_NAMES
      return if named.empty? || @enterprise.call
      return if named.size == SIEM_NAMES.size && named.all? { |name| changes[name].raw.nil? }
      raise Forbidden.new("Audit streaming needs an Enterprise licence.", "enterprise_required")
    end

    @tests = {} of String => Array(Time::Instant)
    @tests_lock = Sync::Mutex.new

    # Only a console session made by signing in: no API token, not even an environment admin token allowed to manage
    # access (`JOOBQUI_ALLOW_ENV_TOKEN_ADMIN`). These routes change what protects every other route.
    def self.require_console_session(principal : Principal) : Nil
      return if principal.cookie && !principal.env
      raise Forbidden.new("Server settings need a signed-in session in the console, not an API token.", "session_required")
    end

    private def throttle_test(client : String) : Nil
      now = Time.instant
      @tests_lock.synchronize do
        recent = (@tests[client]? || [] of Time::Instant).select { |at| now - at < 1.minute }
        raise TooManyRequests.new(60) if recent.size >= TESTS_PER_MINUTE
        recent << now
        @tests[client] = recent
        @tests.reject! { |_, times| times.all? { |at| now - at >= 1.minute } } if @tests.size > 1000
      end
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::ServerSettings::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::UpdateEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::TestEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::RestartEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::LicenceEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::DisconnectEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::ReconnectEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::ServerSettings::ReconnectStatusEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def list : Views::SettingsList
      @admin.list
    end

    def update(req : Request, changes : Hash(String, JSON::Any), confirm : Bool = false) : Views::SettingsList
      raise Invalid.new("values must name at least one setting") if changes.empty?
      raise Invalid.new("values may change at most #{::JoobQUI::Settings::Catalog::ENTRIES.size} settings") if changes.size > ::JoobQUI::Settings::Catalog::ENTRIES.size
      names, critical = ::JoobQUI::Settings::Admin.describe(changes)
      note = req.audit("settings.update", Api.clean(names, 480), nil, critical: critical)
      require_enterprise(changes)
      changed = translate { @admin.update(changes, Api.clean(req.principal.name, 255), confirm) }
      note.detail = changed.empty? ? "nothing changed" : "#{changed.size} changed"
      note.target = Api.clean(changed.sort.join(", "), 480) unless changed.empty?
      @admin.list
    end

    def test(req : Request, kind : String, changes : Hash(String, JSON::Any), to : String?) : Views::SettingTest
      raise NotFound.new("No such test: redis, postgres or smtp") unless ::JoobQUI::Settings::Admin::KINDS.includes?(kind)
      req.audit("settings.test", kind)
      throttle_test(req.client)
      result = translate { @admin.test(kind, changes, to) }
      req.note.try { |n| n.outcome = "failed" } unless result.ok
      Views::SettingTest.new(result.ok, result.message)
    end

    def restart(req : Request) : Views::Restarting
      req.audit("settings.restart", "this instance")
      @admin.restart
      Views::Restarting.new(true)
    end

    def licence : Views::Licence
      @admin.licence
    end

    def disconnect(req : Request, force : Bool) : Views::Licence
      note = req.audit("licence.disconnect", "", force ? "force" : nil, critical: true)
      outcome = translate { @admin.disconnect(force) }
      raise Conflict.new("This server is not connected to JoobQ.") if outcome.not_connected?
      note.detail = outcome.forced? ? "removed here; the portal did not accept it" : "disabled on the portal"
      @admin.licence
    end

    # The start is audited as `licence.reconnect`; how it ended (approved, denied, expired, failed), later and from the
    # fiber that polls the portal, as `licence.reconnect.finish` in the name of the admin who started it.
    def reconnect(req : Request) : Views::Reconnect
      req.audit("licence.reconnect", "", nil, critical: true)
      # Plain values only: the callback runs long after this request (and its context) is gone.
      request_id = req.context.response.headers["X-Request-Id"]? || ""
      finished = Resources::ServerSettings.reconnect_auditor(@audit, req.principal.name, req.principal.role.wire, req.client, request_id)
      translate { @admin.reconnect(finished) }
    end

    # The audit row of how a reconnect ended, written later by the fiber that polls the portal.
    def self.reconnect_auditor(audit : AuditLog, actor : String, role : String, client : String, request_id : String) : Proc(String, String?, Nil)
      ->(status : String, error : String?) {
        outcome = status == "connected" ? "success" : (status == "denied" ? "denied" : "failure")
        begin
          audit.record(actor, role, client, "licence.reconnect.finish", "", Api.clean("#{status}#{error ? " (#{error})" : ""}", 200), outcome, request_id)
        rescue ex
          ::Log.for("joobqui.settings").error { "The end of a reconnect could not be audited (#{ex.class.name})." }
        end
        nil
      }
    end

    def reconnect_state : Views::Reconnect
      @admin.reconnect_state || raise NotFound.new("No reconnect was started on this instance.")
    end

    private def translate(&)
      yield
    rescue ex : Api::Error
      raise ex
    rescue ex : ::JoobQUI::Settings::Busy
      raise TooManyRequests.new(10)
    rescue ex : ::JoobQUI::Settings::Rejected
      raise Api.error(422, "invalid_settings", ex.message.to_s, JSON::Any.new({"fields" => JSON::Any.new(ex.fields.transform_values { |m| JSON::Any.new(m) })}))
    rescue ex : ::JoobQUI::Settings::Unavailable
      raise Api.error(ex.http_status, ex.code, ex.message.to_s)
    rescue ex : ::JoobQUI::Bootstrap::Connector::Refused
      code = PORTAL_CODES.includes?(ex.code) ? ex.code : "license_service_unavailable"
      if ex.forceable?
        raise Api.error(409, code, "#{ex.message} Disconnect with force to remove the licence here anyway.", JSON::Any.new({"force_available" => JSON::Any.new(true)}))
      end
      raise Api.error(502, code, ex.message.to_s)
    rescue ex : ::JoobQUI::Bootstrap::Invalid
      raise Api.error(503, "data_dir_not_writable", ex.message.to_s)
    rescue ex : DB::Error | IO::Error | ::Redis::Error
      # Logged with its class only (a driver's message can hold a URL); the handler audits the failure.
      ::Log.for("joobqui.settings").error { "A settings call failed (#{ex.class.name})." }
      raise Api.error(503, "settings_unavailable", "The settings could not be read or saved right now. Nothing was changed; try again.")
    end
  end
end
