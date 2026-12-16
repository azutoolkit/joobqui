module JoobQUI::Api::Resources
  # The Settings page of the self-hosted server: the catalogue of settings with where each value comes from, partial
  # updates (connections tested first), connection tests and the restart. Admins only, from a console session; every change is audited, critically for
  # access, security and connections. No answer ever holds a secret's value.
  class ServerSettings
    # Connection tests per client and minute (each instance counts its own).
    TESTS_PER_MINUTE = 10

    def initialize(@admin : ::JoobQUI::Settings::Admin, @audit : AuditLog = NoAuditLog.new)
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
    end

    def list : Views::SettingsList
      @admin.list
    end

    def update(req : Request, changes : Hash(String, JSON::Any), confirm : Bool = false) : Views::SettingsList
      raise Invalid.new("values must name at least one setting") if changes.empty?
      raise Invalid.new("values may change at most #{::JoobQUI::Settings::Catalog::ENTRIES.size} settings") if changes.size > ::JoobQUI::Settings::Catalog::ENTRIES.size
      names, critical = ::JoobQUI::Settings::Admin.describe(changes)
      note = req.audit("settings.update", Api.clean(names, 480), nil, critical: critical)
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
    rescue ex : ::JoobQUI::Bootstrap::Invalid
      raise Api.error(503, "data_dir_not_writable", ex.message.to_s)
    rescue ex : DB::Error | IO::Error | ::Redis::Error
      # Logged with its class only (a driver's message can hold a URL); the handler audits the failure.
      ::Log.for("joobqui.settings").error { "A settings call failed (#{ex.class.name})." }
      raise Api.error(503, "settings_unavailable", "The settings could not be read or saved right now. Nothing was changed; try again.")
    end
  end
end
