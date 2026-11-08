require "db"
require "log"
require "./store"
require "./checks"
require "../bootstrap"

module JoobQUI::Settings
  # Start-up: the settings saved in the console (the `settings` table) fill every name the environment and the
  # bootstrap file leave unset, before anything reads `ENV`. The table is read with a plain connection on `DATABASE_URL`
  # (no pool, no schema), and skipped while it does not exist (before the first migration). What each setting was when
  # the process started is kept, so the console can say which saved changes wait for a restart.
  module Boot
    Log = ::Log.for("joobqui.settings")

    @@started = {} of String => String?

    @@not_applied = [] of Checks::Skipped

    # The saved values this start left out (shown on the Settings page), and what it did instead.
    def self.not_applied : Array(Checks::Skipped)
      @@not_applied
    end

    # What a left-out value must not open up. Email verification left out while sign-up is open: sign-up is closed for
    # this run, or anyone could make an active account without proving the address. Single sign-on left out while
    # "single sign-on only" is saved: passwords keep working (else nobody could sign in), loudly.
    private def self.fail_closed(env : Hash(String, String) | ENV.class, saved : Hash(String, Saved), skipped : Array(Checks::Skipped),
                                 error : Proc(String, Nil)) : Array(Checks::Skipped)
      extra = [] of Checks::Skipped
      if skipped.any? { |item| item.name == "JOOBQUI_REQUIRE_EMAIL_VERIFICATION" } && env["JOOBQUI_SIGNUP"]?.try(&.strip.downcase) == "open"
        env["JOOBQUI_SIGNUP"] = "closed"
        extra << Checks::Skipped.new("JOOBQUI_SIGNUP", "email verification could not be applied", "sign-up is CLOSED for this run")
        error.call("sign-up is CLOSED for this run: it is open, but email verification could not be applied. Fix email verification or mail on the Settings page, then restart.")
      end
      if skipped.any? { |item| Checks::SSO_NAMES.includes?(item.name) } && Api::Sso::Config.truthy?(env["JOOBQUI_OIDC_ONLY"]?, false)
        extra << Checks::Skipped.new("JOOBQUI_OIDC_ONLY", "single sign-on could not be applied", "passwords work for EVERY account until single sign-on is fixed")
        error.call("single sign-on only (JOOBQUI_OIDC_ONLY) is set, but single sign-on could not be applied: passwords work for EVERY account until it is fixed on the Settings page.")
      end
      extra
    end

    # The bootstrap file as the Settings page writes it, with its key kept before the key leaves the environment.
    class_property bootstrap_store : Bootstrap::Store? = nil

    # Each catalogued setting's value when this process started (nil: unset, the default applied).
    def self.started : Hash(String, String?)
      @@started
    end

    # Fills *env* from *saved* (names the environment, the file or an earlier step already set are kept), then records
    # what every catalogued setting starts with. Returns the names it filled.
    def self.apply(saved : Hash(String, Saved), env : Hash(String, String) | ENV.class = ENV,
                   error : Proc(String, Nil) = ->(text : String) { Log.error { text }; STDERR.puts "ERROR: #{text}"; nil }) : Array(String)
      filled = [] of String
      saved.each do |name, item|
        entry = Catalog[name]? || next
        next unless entry.store.database? && !Bootstrap.set?(env, name)
        env[name] = item.value
        filled << name
      end
      # A saved value that would stop the start (the console checks before saving, but the rules or the environment may
      # have changed since) is left out, so the server starts and an admin can fix it in the console. Said at ERROR level
      # with what it means, and shown on the Settings page (`not_applied`).
      skipped = Checks.drop_failing(env, filled)
      skipped.each do |item|
        filled.delete(item.name)
        error.call("the setting #{item.name} saved in the console was not applied (with it the server would not start): #{item.effect}. Fix it on the Settings page.")
      end
      skipped.concat(fail_closed(env, saved, skipped, error))
      @@not_applied = skipped
      remember(env)
      filled
    end

    def self.remember(env : Hash(String, String) | ENV.class = ENV) : Nil
      @@started = Catalog::ENTRIES.to_h { |entry| {entry.name, env[entry.name]?.try(&.strip.presence)} }
    end

    # The rows of the `settings` table at *url*; nil when the table does not exist yet. Waits for PostgreSQL like the
    # migrations do (up to *wait*), then raises the last error.
    def self.rows(url : String, wait : Time::Span = 60.seconds) : Array(Row)?
      deadline = Time.instant + wait
      pause = 1.second
      loop do
        begin
          return read(url)
        rescue ex : DB::Error | IO::Error | Socket::Error
          raise ex if Time.instant + pause > deadline
          Log.warn { "Reading the saved settings failed (#{ex.class.name}); trying again in #{pause.total_seconds.to_i}s" }
          sleep pause
          pause = Math.min(pause * 2, 8.seconds)
        end
      end
    end

    private def self.read(url : String) : Array(Row)?
      DB.open(url) do |db|
        return nil if db.query_one("SELECT to_regclass('settings')::text", as: String?).nil?
        rows = [] of Row
        db.query("SELECT name, value, updated_at, updated_by FROM settings") do |result|
          result.each { rows << Row.new(result.read(String), result.read(String), result.read(Time), result.read(String)) }
        end
        rows
      end
    end
  end
end
