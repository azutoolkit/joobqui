require "base64"
require "json"
require "random/secure"
require "sync/mutex"
require "./catalog"
require "./live"
require "./store"
require "./box_sealer"
require "./boot"
require "../bootstrap/connection_check"
require "../bootstrap/enrollment"
require "../base_service"
require "../email_service"

module JoobQUI::Settings
  # What the licence check-ins of this process say, for the Licence card.
  record Runtime, status : String, eligible : Bool, tier : String, last_check_in : Time?

  # Changes the console asked for that cannot be saved, by setting name (the messages never hold a value).
  class Rejected < Exception
    getter fields : Hash(String, String)

    def initialize(@fields : Hash(String, String))
      super("#{fields.size == 1 ? "A setting" : "#{fields.size} settings"} cannot be saved: #{fields.map { |name, message| "#{name} #{message}" }.join("; ")}")
    end
  end

  # The bootstrap file cannot be written, the portal refused, or this build cannot connect: the message is shown as is.
  class Unavailable < Exception
    getter code : String
    getter http_status : Int32

    def initialize(@code : String, message : String, @http_status : Int32 = 503)
      super(message)
    end
  end

  # The settings an admin changes in the console, and the licence card. Values come, in this order, from the operator's
  # environment (shown locked), the bootstrap file (connections, public address) or the `settings` table, else the
  # default. Connection changes are tested before they are saved, and written to the bootstrap file under its lock.
  # Saving bumps `Live::VERSION_KEY` (*notify*), so every instance reloads its live settings and sees what now waits for
  # a restart; *restart* replaces this process (graceful stop, then exec).
  class Admin
    alias Result = Bootstrap::ConnectionCheck::Result
    alias Values = Hash(String, String)

    REDIS_NAMES = Bootstrap::ConnectionCheck::REDIS_NAMES
    MAIL_NAMES  = %w[SMTP_HOST SMTP_PORT SMTP_USERNAME SMTP_PASSWORD SMTP_FROM SMTP_FROM_NAME]
    EMAIL       = /\A[^@\s]{1,64}@[^@\s]{1,253}\z/

    @session : Bootstrap::DeviceSession? = nil
    @organization_name : String? = nil
    @lock = Sync::Mutex.new

    def initialize(@bootstrap : Bootstrap::Store, @store : Store, @sealer : Sealer,
                   @env : Hash(String, String) | ENV.class = ENV,
                   @operator : Set(String) = Bootstrap.operator_environment,
                   @started : Hash(String, String?) = Boot.started,
                   @started_license : String? = Bootstrap.started_license,
                   @connector : Bootstrap::Connector? = nil,
                   @runtime : Proc(Runtime?) = -> { nil.as(Runtime?) },
                   @notify : Proc(Nil) = -> { },
                   @reload : Proc(Nil) = -> { },
                   @restart : Proc(Nil) = -> { },
                   @redis_check : Proc(Values, Result) = ->(values : Values) { Bootstrap::ConnectionCheck.redis(values) },
                   @postgres_check : Proc(String, Result) = ->Admin.check_postgres(String),
                   @smtp_check : Proc(Values, String, Result) = ->(values : Values, to : String) { Admin.send_test_mail(values, to) },
                   @pause : Proc(Time::Span, Nil)? = nil)
    end

    # Called after a save, once the change is stored (the self-hosted server reloads its live settings here).
    property reload : Proc(Nil)

    def locked?(name : String) : Bool
      @operator.includes?(name)
    end

    # --- reading ------------------------------------------------------------------------------------------------------

    def list : Api::Views::SettingsList
      document = load_document
      unreadable = [] of String
      saved = @store.read(@sealer, unreadable)
      items = Catalog::ENTRIES.map { |entry| view(entry, document, saved) }
      pending = items.select(&.pending_restart).map { |item| Api::Views::PendingSetting.new(item.name, item.label) }
      pending << Api::Views::PendingSetting.new("licence", "Licence") if licence_pending?(document)
      groups = Group.values.map { |group| Api::Views::SettingGroup.new(group.wire, group.label, group.critical?) }
      Api::Views::SettingsList.new(groups, items, pending, unreadable)
    end

    # The values the live settings have now (every live name the environment does not set; nil: the default).
    def live_values : Hash(String, String?)
      saved = @store.read(@sealer)
      Catalog.live_names.reject { |name| locked?(name) }.to_h { |name| {name, saved[name]?.try(&.value)} }
    end

    private def view(entry : Entry, document : Bootstrap::Document?, saved : Hash(String, Saved)) : Api::Views::Setting
      locked = entry.editable? && locked?(entry.name)
      record = entry.store.database? && !locked ? saved[entry.name]? : nil
      source, value = current(entry, document, saved)
      pending = entry.editable? && !locked && entry.apply.restart? && value != @started[entry.name]?
      Api::Views::Setting.new(entry.name, entry.group.wire, entry.label, entry.kind.wire, entry.help, entry.store.to_s.underscore,
        entry.apply.to_s.underscore, entry.editable? && !locked, locked, entry.secret?, !value.nil?, entry.secret? ? nil : value,
        entry.default, source, entry.options, entry.min, entry.max, pending, record.try(&.updated_at.to_unix_ms), record.try(&.updated_by))
    end

    # Where the value of *entry* comes from now, and the value.
    private def current(entry : Entry, document : Bootstrap::Document?, saved : Hash(String, Saved)) : {String, String?}
      if !entry.editable? || locked?(entry.name)
        value = @env[entry.name]?.try(&.strip.presence)
        return {value ? "environment" : "default", value}
      end
      value = entry.store.file? ? document.try(&.values[entry.name]?) : saved[entry.name]?.try(&.value)
      value ? {entry.store.file? ? "file" : "database", value} : {"default", nil}
    end

    private def load_document : Bootstrap::Document?
      @bootstrap.load
    rescue Bootstrap::Invalid
      nil
    end

    # --- saving -------------------------------------------------------------------------------------------------------

    # The names of a change, for the audit row (never the values), and whether one of them is in a critical group.
    def self.describe(changes : Hash(String, JSON::Any)) : {String, Bool}
      {changes.keys.sort.join(", "), changes.keys.any? { |name| Catalog[name]?.try(&.group.critical?) || false }}
    end

    # Saves a partial change (`{name => value}`, null going back to the default). Every name is checked first; nothing is
    # saved unless all of them pass. Raises `Rejected` (per field) or `Unavailable`. Returns the names it changed.
    def update(changes : Hash(String, JSON::Any), by : String) : Array(String)
      wanted = checked(changes)
      document = load_document
      saved = @store.read(@sealer)
      # Only what differs from what is saved now.
      wanted.select! do |name, value|
        entry = Catalog[name]?.not_nil!
        value != (entry.store.file? ? document.try(&.values[name]?) : saved[name]?.try(&.value))
      end
      return [] of String if wanted.empty?
      file = wanted.select { |name, _| Catalog[name]?.not_nil!.store.file? }
      database = wanted.reject { |name, _| file.has_key?(name) }
      test_connections(file, document) unless file.empty?
      save_file(file) unless file.empty?
      database.each { |name, value| @store.write(@sealer, name, value, by) }
      @notify.call
      @reload.call
      wanted.keys
    end

    # Each value normalized; the errors of all of them at once.
    private def checked(changes : Hash(String, JSON::Any)) : Hash(String, String?)
      errors = {} of String => String
      wanted = {} of String => String?
      changes.each do |name, raw|
        entry = Catalog[name]?
        if entry.nil?
          errors[name] = "is not a setting the console can change"
        elsif !entry.editable?
          errors[name] = "is read-only here"
        elsif locked?(name)
          errors[name] = "is set by the environment; change it there"
        elsif raw.raw.nil?
          wanted[name] = nil
        elsif text = (raw.as_s? || raw.as_bool?.try(&.to_s) || raw.as_i64?.try(&.to_s))
          begin
            wanted[name] = Catalog.normalize(entry, text)
          rescue ex : Invalid
            errors[name] = ex.message.to_s
          end
        else
          errors[name] = "must be text, a number, true or false, or null"
        end
      end
      raise Rejected.new(errors) unless errors.empty?
      wanted
    end

    # A connection is saved only when it works; the public address cannot move under a licence issued for it.
    private def test_connections(file : Hash(String, String?), document : Bootstrap::Document?) : Nil
      errors = {} of String => String
      if file.has_key?("JOOBQUI_PUBLIC_URL") && document.try(&.license)
        errors["JOOBQUI_PUBLIC_URL"] = "cannot change while the server is connected: the licence is issued for the current address. Disconnect it on the Licence card first, then connect again at the new address"
      end
      if file.has_key?("DATABASE_URL") && file["DATABASE_URL"].nil?
        errors["DATABASE_URL"] = "cannot be cleared: the server keeps its accounts there"
      end
      candidate = connections(document, file)
      if changed = REDIS_NAMES.find { |name| file.has_key?(name) }
        result = @redis_check.call(candidate)
        errors[changed] = "was not saved: #{result.message}" unless result.ok
      end
      if url = file["DATABASE_URL"]?
        result = @postgres_check.call(url)
        errors["DATABASE_URL"] = "was not saved: #{result.message}" unless result.ok
      end
      raise Rejected.new(errors) unless errors.empty?
    end

    # The connection settings with *changes* applied: what the environment sets, else the change, else the file.
    private def connections(document : Bootstrap::Document?, changes : Hash(String, String?)) : Values
      values = Values.new
      Catalog.names(Storage::File).each do |name|
        value = if locked?(name)
                  @env[name]?
                elsif changes.has_key?(name)
                  changes[name]
                else
                  document.try(&.values[name]?)
                end
        values[name] = value if value
      end
      values
    end

    private def save_file(changes : Hash(String, String?)) : Nil
      @bootstrap.locked do
        current = @bootstrap.load
        values = current.try(&.values.dup) || Values.new
        changes.each { |name, value| value ? (values[name] = value) : values.delete(name) }
        @bootstrap.save(values, current.try(&.license))
      end
    rescue ex : Bootstrap::Invalid
      raise Unavailable.new("data_dir_not_writable", ex.message.to_s)
    end

    # --- tests --------------------------------------------------------------------------------------------------------

    KINDS = %w[redis postgres smtp]

    # Tries a connection with *changes* (unsaved values, secrets left out reuse the saved ones) over what applies now.
    def test(kind : String, changes : Hash(String, JSON::Any), to : String?) : Result
      relevant = case kind
                 when "smtp"     then MAIL_NAMES
                 when "postgres" then ["DATABASE_URL"]
                 else                 REDIS_NAMES
                 end
      wanted = checked(changes.select { |name, _| relevant.includes?(name) && !locked?(name) })
      document = load_document
      case kind
      when "redis"
        @redis_check.call(connections(document, wanted))
      when "postgres"
        url = connections(document, wanted)["DATABASE_URL"]? || return Result.new(false, "Enter the PostgreSQL URL.")
        @postgres_check.call(url)
      else
        address = to.try(&.strip).presence
        raise Rejected.new({"to" => "must be an email address to send the test message to"}) unless address && EMAIL.matches?(address)
        @smtp_check.call(mail(wanted), address)
      end
    end

    # The mail settings with *changes* applied over the environment and the saved ones.
    private def mail(changes : Hash(String, String?)) : Values
      saved = @store.read(@sealer)
      values = Values.new
      MAIL_NAMES.each do |name|
        value = if locked?(name)
                  @env[name]?
                elsif changes.has_key?(name)
                  changes[name]
                else
                  saved[name]?.try(&.value)
                end
        value ||= Catalog[name]?.try(&.default)
        values[name] = value if value
      end
      values
    end

    def self.check_postgres(url : String) : Result
      Bootstrap::ConnectionCheck.postgres(url)
    end

    # Sends one test message with *values*, giving up after `ConnectionCheck::TIMEOUT`.
    def self.send_test_mail(values : Values, to : String) : Result
      host, user = values["SMTP_HOST"]?, values["SMTP_USERNAME"]?
      return Result.new(false, "Enter the SMTP host and user name: mail is sent only with both.") unless EmailService.ready?(host, user)
      password = values["SMTP_PASSWORD"]? || ""
      Bootstrap::ConnectionCheck.within("Mail", [password]) do
        client = SmtpClient.new(host.not_nil!, (values["SMTP_PORT"]? || "587").to_i, user.not_nil!, password,
          values["SMTP_FROM"]? || "noreply@joobq.io", values["SMTP_FROM_NAME"]? || "JoobQ")
        client.deliver(to, "JoobQ test message", "<p>This is a test message from your JoobQ server's Settings page. Mail works.</p>")
        Result.new(true, "Sent a test message to #{to}.")
      end
    end

    def restart : Nil
      @restart.call
    end

    # --- licence ------------------------------------------------------------------------------------------------------

    def licence : Api::Views::Licence
      document = load_document
      key = document.try(&.license)
      connector = @connector
      described = connector && key ? connector.describe(key) : nil
      deployment = key.try { |license| Licensing::SmartToken.parse?(license.strip, nil, verify: false).try(&.claims.deployment_id.to_s) }
      runtime = key ? @runtime.call : nil
      Api::Views::Licence.new(!key.nil?, described.try(&.organization_id), key ? @lock.synchronize { @organization_name } : nil,
        deployment, described.try(&.tier) || runtime.try(&.tier), runtime.try(&.status), runtime.try(&.eligible),
        described.try(&.origin), runtime.try(&.last_check_in.try(&.to_unix_ms)), !key.nil? && !document.try(&.installation_seed).nil?,
        licence_pending?(document), reconnect_state)
    end

    private def licence_pending?(document : Bootstrap::Document?) : Bool
      document.try(&.license) != @started_license
    end

    def disconnect(force : Bool) : Bootstrap::Enrollment::Disconnected
      connector = @connector || raise Unavailable.new("connect_unavailable", "This build does not connect to JoobQ.", 404)
      Bootstrap::Enrollment.disconnect(@bootstrap, connector, force: force)
    rescue ex : Bootstrap::Invalid
      raise Unavailable.new("data_dir_not_writable", ex.message.to_s)
    end

    # Starts a device-code connect for the public address (a new one replaces one still pending); once the code is
    # approved on the portal the licence is saved in the bootstrap file and this instance restarts to use it.
    def reconnect : Api::Views::Reconnect
      connector = @connector || raise Unavailable.new("connect_unavailable", "This build does not connect to JoobQ.", 404)
      origin = public_url || raise Rejected.new({"JOOBQUI_PUBLIC_URL" => "must be set before the server can connect: it is the address the licence is issued for"})
      seed = load_document.try(&.installation_seed) || Random::Secure.random_bytes(32)
      authorization = connector.authorize(origin, @env["JOOBQUI_DEPLOYMENT_NAME"]? || "", connector.public_key(seed))
      session = Bootstrap::DeviceSession.new(connector, authorization, origin, seed, @pause)
      previous = @lock.synchronize { @session.tap { @session = session } }
      previous.try(&.cancel)
      spawn(name: "joobqui-settings-reconnect") { poll(session) }
      reconnect_state.not_nil!
    end

    def reconnect_state : Api::Views::Reconnect?
      session = @lock.synchronize { @session } || return nil
      auth = session.authorization
      Api::Views::Reconnect.new(session.status, auth.user_code, auth.verification_uri, auth.verification_uri_complete, session.expires_in, session.error)
    end

    private def poll(session : Bootstrap::DeviceSession) : Nil
      session.run do |connected|
        Bootstrap::Enrollment.keep_license(@bootstrap, connected.license_key, session.seed)
        @lock.synchronize { @organization_name = connected.organization_name.presence }
        ::Log.for("joobqui.settings").info { "Connected to JoobQ again (organization #{connected.organization_id}); restarting to use the new licence." }
      end
      # The portal replaced this deployment's credentials: the ones this process runs with no longer work (check-ins,
      # Sign in with JoobQ), so it restarts at once with the new licence.
      @restart.call if session.status == "connected"
    rescue ex
      ::Log.for("joobqui.settings").error { "Reconnecting to JoobQ stopped (#{ex.class.name})." }
    end

    # The address the licence is asked for: the environment's, else the one saved now (perhaps changed since the start).
    # Without one saved, the address the current licence was issued for.
    private def public_url : String?
      return @env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence) if locked?("JOOBQUI_PUBLIC_URL")
      document = load_document
      if saved = document.try(&.values["JOOBQUI_PUBLIC_URL"]?)
        return saved
      end
      connector, key = @connector, document.try(&.license)
      connector && key ? connector.describe(key).try(&.origin) : nil
    end
  end
end
