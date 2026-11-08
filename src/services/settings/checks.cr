require "./catalog"

module JoobQUI::Settings
  # The rules the server applies to its configuration when it starts, run on a candidate environment: before the
  # console saves a change (`Admin#update` refuses one that would stop the next start) and at the start itself
  # (`Boot.apply` skips a saved value that breaks one, so a bad save degrades the server instead of crash-looping it).
  #
  # Each check names the settings that take part in it. A message names settings and rules, never a value.
  module Checks
    alias Env = Hash(String, String)

    # *effect* says, for the log and the console, what the server does without the values a start had to leave out.
    record Check, names : Array(String), run : Proc(Env, String?), effect : String

    # A saved value a start left out, why, and what that means for this run.
    record Skipped, name : String, reason : String, effect : String

    # The issuer last: leaving it out turns single sign-on off, so every other name is tried alone first (a bad role map
    # alone is left out, the provider stays).
    SSO_NAMES = %w[JOOBQUI_OIDC_ROLE_MAP JOOBQUI_OIDC_SCOPES JOOBQUI_OIDC_GROUPS_CLAIM JOOBQUI_OIDC_ALLOWED_DOMAINS
      JOOBQUI_OIDC_NAME JOOBQUI_OIDC_AUTO_CREATE JOOBQUI_OIDC_LINK_BY_EMAIL JOOBQUI_OIDC_ONLY JOOBQUI_OIDC_CLIENT_ID
      JOOBQUI_OIDC_CLIENT_SECRET JOOBQUI_OIDC_ISSUER]

    # The rule `boot_checks` applies to the SDK token in production; the console applies it always.
    def self.sdk_token_problem(token : String?) : String?
      token = token.try(&.strip.presence) || return nil
      return nil unless token.size < 32 || token.chars.uniq.size == 1
      "JOOBQUI_SDK_TOKEN is too weak: every SDK worker and producer authenticates with it. Use at least 32 random characters (openssl rand -hex 32)."
    end

    private def self.on?(value : String?) : Bool
      %w[1 true yes on].includes?(value.try(&.strip.downcase))
    end

    CHECKS = [
      # Single sign-on: what `Api::Sso::Config.from_env` refuses stops the start.
      Check.new(SSO_NAMES + ["JOOBQUI_PUBLIC_URL"], ->(env : Env) {
        begin
          Api::Sso::Config.from_env(env)
          nil
        rescue ex : Api::Sso::ConfigError
          "single sign-on would not start: #{ex.message.to_s.gsub(/"[^"]*"/, "an entry")}"
        end.as(String?)
      }, "single sign-on is OFF"),
      Check.new(["JOOBQUI_MFA_REQUIRED_ROLES"], ->(env : Env) {
        begin
          Api::Mfa::Service.required_from_env(env["JOOBQUI_MFA_REQUIRED_ROLES"]?)
          nil
        rescue ArgumentError
          "must list only viewer, operator or admin".as(String?)
        end
      }, "no role is required to use two-factor authentication from the console's list"),
      # An entry the engine would skip is a typo here.
      Check.new(["JOOBQUI_WORKFLOW_ATTRIBUTES"], ->(env : Env) {
        text = env["JOOBQUI_WORKFLOW_ATTRIBUTES"]?.to_s
        entries = text.split(',').map(&.strip).reject(&.empty?)
        entries.size == Api::DeclaredAttributes.parse(text).size ? nil : "every entry must be name:type (types keyword, int, float, bool, time)".as(String?)
      }, "no search attribute is registered from the console's list"),
      Check.new(["JOOBQUI_SDK_TOKEN"], ->(env : Env) { sdk_token_problem(env["JOOBQUI_SDK_TOKEN"]?) }, "the SDK gateway answers 503: no SDK worker or producer can connect"),
      # The idle size first: when only it is left out, the pool size saved with it still applies.
      Check.new(%w[JOOBQUI_DB_IDLE_POOL_SIZE JOOBQUI_DB_POOL_SIZE], ->(env : Env) {
        pool = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?) || 20
        idle = env["JOOBQUI_DB_IDLE_POOL_SIZE"]?.try(&.to_i?)
        idle && idle > pool ? "idle PostgreSQL connections (JOOBQUI_DB_IDLE_POOL_SIZE) cannot exceed the pool size (JOOBQUI_DB_POOL_SIZE)".as(String?) : nil
      }, "the default PostgreSQL pool sizes apply"),
      # Production refuses to start with verification on and no way to send the mail (boot_checks).
      Check.new(%w[JOOBQUI_REQUIRE_EMAIL_VERIFICATION SMTP_HOST SMTP_USERNAME JOOBQUI_PUBLIC_URL], ->(env : Env) {
        required = env["CRYSTAL_ENV"]?.try(&.strip.downcase) == "production" && on?(env["JOOBQUI_REQUIRE_EMAIL_VERIFICATION"]?)
        ready = EmailService.ready?(env["SMTP_HOST"]?, env["SMTP_USERNAME"]?) && !env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence).nil?
        !required || ready ? nil : "email verification needs SMTP_HOST, SMTP_USERNAME and JOOBQUI_PUBLIC_URL: with it on and mail not set up, production refuses to start".as(String?)
      }, "email verification is OFF"),
    ]

    # The checks that fail for *env*.
    def self.failing(env : Env) : Array(Check)
      CHECKS.select { |check| check.run.call(env) }
    end

    # What the change from *current* to *candidate* breaks, by the changed setting it is reported on: a check that already
    # failed before the change is not the change's fault (the environment's own problem is said at the start).
    def self.introduced(current : Env, candidate : Env, changed : Array(String)) : Hash(String, String)
      problems = {} of String => String
      CHECKS.each do |check|
        message = check.run.call(candidate) || next
        next if check.run.call(current)
        # On the changed setting the message names, else the first changed one of the check.
        name = changed.find { |n| check.names.includes?(n) && message.includes?(n) } ||
               check.names.find { |n| changed.includes?(n) } || changed.first? || check.names.first
        problems[name] = message
      end
      problems
    end

    # What leaving out one name alone means, where that is not the whole check's effect.
    EFFECTS = {
      "JOOBQUI_OIDC_ROLE_MAP"      => "single sign-on refuses every sign-in until a role map is saved",
      "JOOBQUI_OIDC_SCOPES"        => "single sign-on asks for the default scopes",
      "JOOBQUI_OIDC_GROUPS_CLAIM"  => "single sign-on reads the default groups claim",
      "JOOBQUI_OIDC_NAME"          => "the sign-in button shows the default name",
      "JOOBQUI_OIDC_LINK_BY_EMAIL" => "single sign-on does not link accounts by email",
      "JOOBQUI_DB_POOL_SIZE"       => "the default PostgreSQL pool size applies",
      "JOOBQUI_DB_IDLE_POOL_SIZE"  => "the default number of idle PostgreSQL connections applies",
    }

    # Names never left out alone, because their default lets more in (any email domain, accounts made on first sign-in,
    # passwords for everyone): when one of them breaks a check, the check's whole set is left out (single sign-on off).
    NOT_ALONE = %w[JOOBQUI_OIDC_ALLOWED_DOMAINS JOOBQUI_OIDC_AUTO_CREATE JOOBQUI_OIDC_ONLY]

    # Removes from *env* the fewest names of *saved* that make a check fail: for each failing check, each of its saved
    # names alone first (the first whose removal makes it pass is the culprit), then all of them together; when even that
    # does not help, nothing is removed (the environment itself is at fault, and the start says so). Returns what it left
    # out, with the reason and the effect.
    def self.drop_failing(env : Env | ENV.class, saved : Array(String)) : Array(Skipped)
      skipped = [] of Skipped
      CHECKS.each do |check|
        reason = check.run.call(env.to_h.dup) || next
        candidates = check.names.select { |name| saved.includes?(name) && env[name]? && skipped.none? { |s| s.name == name } }
        next if candidates.empty?
        culprits = candidates.find { |name| !NOT_ALONE.includes?(name) && passes_without?(check, env, [name]) }.try { |name| [name] }
        culprits ||= candidates if candidates.size > 1 && passes_without?(check, env, candidates)
        (culprits || next).each do |name|
          env.delete(name)
          skipped << Skipped.new(name, reason, culprits.size == 1 ? EFFECTS[name]? || check.effect : check.effect)
        end
      end
      skipped
    end

    private def self.passes_without?(check : Check, env : Env | ENV.class, names : Array(String)) : Bool
      trial = env.to_h.dup
      names.each { |name| trial.delete(name) }
      check.run.call(trial).nil?
    end
  end
end
