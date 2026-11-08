module JoobQUI::Api::Resources
  # The Settings page of the self-hosted server: the catalogue of settings with where each value comes from, partial
  # updates (connections tested first), connection tests, the restart, and the Licence card (disconnect, reconnect by
  # device code). Admins only, from a console session; every change is audited, critically for access, security,
  # connections and the licence. No answer ever holds a secret's value.
  class ServerSettings
    def initialize(@admin : ::JoobQUI::Settings::Admin)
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

    def update(req : Request, changes : Hash(String, JSON::Any)) : Views::SettingsList
      raise Invalid.new("values must name at least one setting") if changes.empty?
      raise Invalid.new("values may change at most #{::JoobQUI::Settings::Catalog::ENTRIES.size} settings") if changes.size > ::JoobQUI::Settings::Catalog::ENTRIES.size
      names, critical = ::JoobQUI::Settings::Admin.describe(changes)
      note = req.audit("settings.update", Api.clean(names, 480), nil, critical: critical)
      changed = translate { @admin.update(changes, Api.clean(req.principal.name, 255)) }
      note.detail = changed.empty? ? "nothing changed" : "#{changed.size} changed"
      note.target = Api.clean(changed.sort.join(", "), 480) unless changed.empty?
      @admin.list
    end

    def test(req : Request, kind : String, changes : Hash(String, JSON::Any), to : String?) : Views::SettingTest
      raise NotFound.new("No such test: redis, postgres or smtp") unless ::JoobQUI::Settings::Admin::KINDS.includes?(kind)
      req.audit("settings.test", kind)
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

    def reconnect(req : Request) : Views::Reconnect
      req.audit("licence.reconnect", "", nil, critical: true)
      translate { @admin.reconnect }
    end

    def reconnect_state : Views::Reconnect
      @admin.reconnect_state || raise NotFound.new("No reconnect was started on this instance.")
    end

    private def translate(&)
      yield
    rescue ex : ::JoobQUI::Settings::Rejected
      raise Api.error(422, "invalid_settings", ex.message.to_s, JSON::Any.new({"fields" => JSON::Any.new(ex.fields.transform_values { |m| JSON::Any.new(m) })}))
    rescue ex : ::JoobQUI::Settings::Unavailable
      raise Api.error(ex.http_status, ex.code, ex.message.to_s)
    rescue ex : ::JoobQUI::Bootstrap::Connector::Refused
      if ex.http_status.in?(401, 404)
        raise Api.error(409, ex.code, "#{ex.message} Disconnect with force to remove the licence here anyway.", JSON::Any.new({"force_available" => JSON::Any.new(true)}))
      end
      raise Api.error(502, ex.code, ex.message.to_s)
    end
  end
end
