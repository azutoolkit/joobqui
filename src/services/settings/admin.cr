require "base64"
require "json"
require "random/secure"
require "sync/mutex"
require "./catalog"
require "./live"
require "./store"
require "./box_sealer"
require "./boot"
require "./destinations"
require "../bootstrap/connection_check"
require "../base_service"
require "../email_service"

module JoobQUI::Settings
  # Changes the console asked for that cannot be saved, by setting name (the messages never hold a value).
  class Rejected < Exception
    getter fields : Hash(String, String)

    def initialize(@fields : Hash(String, String))
      super("#{fields.size == 1 ? "A setting" : "#{fields.size} settings"} cannot be saved: #{fields.map { |name, message| "#{name} #{message}" }.join("; ")}")
    end
  end

  # Too many connection tests are running (some may still be waiting for a server that does not answer).
  class Busy < Exception
  end

  # The bootstrap file or the settings table cannot be written: the message is shown as is.
  class Unavailable < Exception
    getter code : String
    getter http_status : Int32

    def initialize(@code : String, message : String, @http_status : Int32 = 503)
      super(message)
    end
  end

  # The settings an admin changes in the console. Values come, in this order, from the operator's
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

    @lock = Sync::Mutex.new

    def initialize(@bootstrap : Bootstrap::Store, @store : Store, @sealer : Sealer,
                   @env : Hash(String, String) | ENV.class = ENV,
                   @operator : Set(String) = Bootstrap.operator_environment,
                   @started : Hash(String, String?) = Boot.started,
                   @notify : Proc(Nil) = -> { },
                   @reload : Proc(Nil) = -> { },
                   @restart : Proc(Nil) = -> { },
                   @redis_check : Proc(Values, Result) = ->(values : Values) { Bootstrap::ConnectionCheck.redis(values, cap: MAX_CHECKS) },
                   @postgres_check : Proc(String, Result) = ->Admin.check_postgres(String),
                   @smtp_check : Proc(Values, String, Result) = ->(values : Values, to : String) { Admin.send_test_mail(values, to) },
                   @not_applied : Array(Checks::Skipped) = Boot.not_applied,
                   @egress : Api::Notifications::Egress = Api::Notifications::Egress.new)
    end

    # This process's id: it changes with every start, so the console can tell a restart has happened.
    BOOT_ID = Random::Secure.hex(8)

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
      skipped = @not_applied.to_h { |item| {item.name, item} }
      items = Catalog::ENTRIES.map { |entry| view(entry, document, saved, skipped[entry.name]?) }
      pending = items.select(&.pending_restart).map { |item| Api::Views::PendingSetting.new(item.name, item.label) }
      groups = Group.values.map { |group| Api::Views::SettingGroup.new(group.wire, group.label, group.critical?) }
      Api::Views::SettingsList.new(groups, items, pending, unreadable, BOOT_ID,
        @not_applied.map { |item| Api::Views::NotApplied.new(item.name, item.reason, item.effect) })
    end

    # The environment the next start of this server would see (the operator's, with what is saved now): what a worker
    # that joined by token is sent its settings from (`Settings.worker_bundle`). Holds secrets: never shown.
    def next_start_environment : Values
      effective(load_document, @store.read(@sealer))
    end

    # The values the live settings have now (every live name the environment does not set; nil: the default).
    def live_values : Hash(String, String?)
      saved = @store.read(@sealer)
      Catalog.live_names.reject { |name| locked?(name) }.to_h { |name| {name, saved[name]?.try(&.value)} }
    end

    private def view(entry : Entry, document : Bootstrap::Document?, saved : Hash(String, Saved), skipped : Checks::Skipped?) : Api::Views::Setting
      locked = entry.editable? && locked?(entry.name)
      record = entry.store.database? && !locked ? saved[entry.name]? : nil
      source, value = current(entry, document, saved)
      # A value the start left out is not waiting for a restart: it would be left out again until it is fixed.
      pending = entry.editable? && !locked && entry.apply.restart? && skipped.nil? && canonical(entry, value) != canonical(entry, @started[entry.name]?)
      Api::Views::Setting.new(entry.name, entry.group.wire, entry.label, entry.kind.wire, entry.help, entry.store.to_s.underscore,
        entry.apply.to_s.underscore, entry.editable? && !locked, locked, entry.secret?, !value.nil?, entry.secret? ? nil : value,
        entry.default, source, entry.options, entry.min, entry.max, pending, record.try(&.updated_at.to_unix_ms), record.try(&.updated_by),
        skipped.try { |item| "#{item.reason}; #{item.effect}" })
    end

    # A value in its stored form, so `True` and `true` (or ` 60`) are the same; one that does not pass stays as it is.
    private def canonical(entry : Entry, value : String?) : String?
      value.try { |text| Catalog.normalize(entry, text) rescue text }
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

    # Saves a partial change (`{name => value}`, null going back to the default). Every name is checked first, then the
    # whole configuration the change leads to is run through the start-up rules (`Checks`), connections are tested, and
    # every secret is sealed, all before anything is written; then the database rows (one transaction), then the
    # bootstrap file under its lock. Saves run one at a time. A `DATABASE_URL` change needs *confirm*. Raises `Rejected`
    # (per field), `Unavailable` or `Busy`. Returns the names it changed.
    def update(changes : Hash(String, JSON::Any), by : String, confirm : Bool = false) : Array(String)
      @update_lock.synchronize do
        supplied = checked(changes)
        document = load_document
        saved = @store.read(@sealer)
        # Only what differs from what is saved now is written; the destination rule sees every secret the request
        # brought, so re-entering the saved password to move to another server counts as bringing it.
        wanted = supplied.reject { |name, value| value == saved_value(name, document, saved) }
        next [] of String if wanted.empty?
        file = wanted.select { |name, _| Catalog[name]?.not_nil!.store.file? }
        database = wanted.reject { |name, _| file.has_key?(name) }
        errors = {} of String => String
        if file.has_key?("DATABASE_URL") && !confirm
          errors["DATABASE_URL"] = "needs confirm: true: another database has other accounts and other saved settings (an empty one has none, so nobody could sign in)"
        end
        before, after = effective(document, saved), effective(document, saved, wanted)
        errors.merge!(Destinations.problems(before, after, supplied, ->locked?(String))) { |_, first, _| first }
        errors.merge!(Checks.introduced(before, after, wanted.keys)) { |_, first, _| first }
        egress_problem(wanted["JOOBQUI_SIEM_URL"]?).try { |message| errors["JOOBQUI_SIEM_URL"] ||= message }
        raise Rejected.new(errors) unless errors.empty?
        test_connections(file, document) unless file.empty?
        rows = database.map { |name, value| {name, value.try { |plain| stored(name, plain) }} }
        if file.empty?
          commit(rows, by)
        else
          # Before the rows are committed, the file's lock is taken and the file read and its directory checked (a data
          # volume that cannot take the change fails it with nothing saved), then the lock is given back: other processes
          # on the volume (a connect, a replica starting) do not wait on this database transaction. The write takes the
          # lock again and merges into the file as it is then.
          committed = false
          begin
            @bootstrap.locked do
              @bootstrap.load
              raise Bootstrap::Invalid.new("#{@bootstrap.dir} is not writable") unless @bootstrap.writable?
            end
            commit(rows, by)
            committed = true
            @bootstrap.locked do
              current = @bootstrap.load
              values = current.try(&.values.dup) || Values.new
              file.each { |name, value| value ? (values[name] = value) : values.delete(name) }
              @bootstrap.save(values)
            end
          rescue ex : Bootstrap::Invalid
            after_save if committed # what was saved (the rows) still reaches the instances
            raise Unavailable.new("data_dir_not_writable", ex.message.to_s)
          end
        end
        after_save
        wanted.keys
      end
    end

    @update_lock = Sync::Mutex.new

    # Why the server may not send to *url* (an internal address, plain http), or nil. `Refused` never holds the URL.
    private def egress_problem(url : String?) : String?
      @egress.check(url) if url
      nil
    rescue ex : Api::Notifications::Refused
      ex.message.to_s
    end

    private def commit(rows : Array({String, String?}), by : String) : Nil
      @store.put_all(rows, by)
    rescue ex : DB::Error | IO::Error
      raise Unavailable.new("settings_unavailable", "The settings could not be saved: PostgreSQL did not take them. Nothing was changed.")
    end

    # Tells the other instances (their next poll reloads) and reloads here. A failure here does not undo the save: the
    # instances pick it up at their next reload or restart.
    private def after_save : Nil
      begin
        @notify.call
      rescue ex
        ::Log.for("joobqui.settings").warn { "Saved, but the other instances could not be told (#{ex.class.name}); they apply the change at their next reload or restart." }
      end
      begin
        @reload.call
      rescue ex
        ::Log.for("joobqui.settings").warn { "Saved, but the live settings could not be reloaded here (#{ex.class.name})." }
      end
    end

    private def saved_value(name : String, document : Bootstrap::Document?, saved : Hash(String, Saved)) : String?
      Catalog[name]?.try(&.store.file?) ? document.try(&.values[name]?) : saved[name]?.try(&.value)
    end

    # The value as it is stored: sealed for a secret. Raises `Unavailable` (nothing written yet) when nothing can be sealed.
    private def stored(name : String, plain : String) : String
      return plain unless Catalog[name]?.try(&.secret?)
      @sealer.seal(plain, Sealer.binding(name))
    rescue Sealer::Unreadable
      raise Unavailable.new("secrets_key_required", "Secret settings cannot be saved: the server has no key to seal them with (JOOBQUI_SECRETS_KEY or SESSION_SECRET).")
    end

    # The environment the next start would see: this process's, with every catalogued setting the operator does not set
    # replaced by what is saved now, and *changes* applied over it.
    private def effective(document : Bootstrap::Document?, saved : Hash(String, Saved), changes : Hash(String, String?) = {} of String => String?) : Values
      env = @env.to_h.dup # a copy: `Hash#to_h` is the hash itself
      Catalog::ENTRIES.each do |entry|
        next unless entry.editable? && !locked?(entry.name)
        value = changes.has_key?(entry.name) ? changes[entry.name] : saved_value(entry.name, document, saved)
        value ? (env[entry.name] = value) : env.delete(entry.name)
      end
      env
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

    # A connection is saved only when it works.
    private def test_connections(file : Hash(String, String?), document : Bootstrap::Document?) : Nil
      errors = {} of String => String
      if file.has_key?("DATABASE_URL") && file["DATABASE_URL"].nil?
        errors["DATABASE_URL"] = "cannot be cleared: the server keeps its accounts there"
      end
      candidate = connections(document, file)
      if changed = REDIS_NAMES.find { |name| file.has_key?(name) }
        result = Admin.coarse("Redis", guarded { @redis_check.call(candidate) })
        errors[changed] = "was not saved: #{result.message}" unless result.ok
      end
      if url = file["DATABASE_URL"]?
        result = Admin.coarse("PostgreSQL", guarded { @postgres_check.call(url) })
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
        @bootstrap.save(values)
      end
    rescue ex : Bootstrap::Invalid
      raise Unavailable.new("data_dir_not_writable", ex.message.to_s)
    end

    # --- tests --------------------------------------------------------------------------------------------------------

    KINDS = %w[redis postgres smtp]

    # Tries a connection with *changes* (unsaved values over what applies now). A stored password goes only to the server
    # it belongs to: to test another host, port or user, the request carries the password (else `Rejected`). Answers in
    # coarse words (connected, unreachable, timed out, authentication failed, TLS failed), so the test is no port scanner.
    def test(kind : String, changes : Hash(String, JSON::Any), to : String?) : Result
      relevant = case kind
                 when "smtp"     then MAIL_NAMES
                 when "postgres" then ["DATABASE_URL"]
                 else                 REDIS_NAMES
                 end
      wanted = checked(changes.select { |name, _| relevant.includes?(name) && !locked?(name) })
      document = load_document
      saved = @store.read(@sealer)
      # Before anything connects: a saved secret only goes to its own server (`Destinations`).
      problems = Destinations.problems(effective(document, saved), effective(document, saved, wanted), wanted, ->locked?(String))
      raise Rejected.new(problems) unless problems.empty?
      case kind
      when "redis"
        candidate = connections(document, wanted)
        Admin.coarse("Redis", guarded { @redis_check.call(candidate) })
      when "postgres"
        url = connections(document, wanted)["DATABASE_URL"]? || return Result.new(false, "Enter the PostgreSQL URL.")
        Admin.coarse("PostgreSQL", guarded { @postgres_check.call(url) })
      else
        address = to.try(&.strip).presence
        raise Rejected.new({"to" => "must be an email address to send the test message to"}) unless address && EMAIL.matches?(address)
        Admin.coarse("Mail", guarded { @smtp_check.call(mail(wanted), address) })
      end
    end

    # At most this many connection checks at once, counting the ones that gave up waiting but have not ended yet: the
    # default checks claim a slot atomically (`ConnectionCheck.within` with `cap`) and refuse when none is free.
    MAX_CHECKS = 4

    private def guarded(& : -> Result) : Result
      yield
    rescue Bootstrap::ConnectionCheck::Busy
      raise Busy.new
    end

    # A failed check in coarse words; what it found when it worked (the server's version) is kept.
    def self.coarse(what : String, result : Result) : Result
      return result if result.ok || result.message.starts_with?("Enter ") || result.message.includes?("too old")
      text = result.message
      reason = case text
               when /auth|password|NOAUTH|WRONGPASS|denied|\b53[0-9]\b/i then "authentication failed"
               when /did not answer|timed? ?out|timeout/i                then "timed out"
               when /tls|ssl|certificate|handshake/i                     then "TLS failed"
               else                                                           "unreachable"
               end
      Result.new(false, "#{what}: #{reason}.")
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
      Bootstrap::ConnectionCheck.postgres(url, cap: MAX_CHECKS)
    end

    # Sends one test message with *values*, giving up after `ConnectionCheck::TIMEOUT`.
    def self.send_test_mail(values : Values, to : String) : Result
      host, user = values["SMTP_HOST"]?, values["SMTP_USERNAME"]?
      return Result.new(false, "Enter the SMTP host and user name: mail is sent only with both.") unless EmailService.ready?(host, user)
      password = values["SMTP_PASSWORD"]? || ""
      Bootstrap::ConnectionCheck.within("Mail", [password], cap: MAX_CHECKS) do
        client = SmtpClient.new(host.not_nil!, (values["SMTP_PORT"]? || "587").to_i, user.not_nil!, password,
          values["SMTP_FROM"]? || EmailService.default_from(user, host), values["SMTP_FROM_NAME"]? || "JoobQ")
        client.deliver(to, "JoobQ test message", "<p>This is a test message from your JoobQ server's Settings page. Mail works.</p>")
        Result.new(true, "Sent a test message to #{to}.")
      end
    end

    def restart : Nil
      @restart.call
    end
  end

  # What a worker that joined by token is sent: the settings a worker reads as the next start of this server would see
  # them (operator environment, then what is saved). `Api::WorkerJoin::Bundle.build` keeps only `Catalog.worker_names`.
  def self.worker_bundle(admin : Admin) : Api::WorkerJoin::Bundle
    Api::WorkerJoin::Bundle.build(admin.next_start_environment)
  end
end
