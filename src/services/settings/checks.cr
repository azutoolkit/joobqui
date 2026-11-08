require "./catalog"

module JoobQUI::Settings
  # The rules the server applies to its configuration when it starts, run on a candidate environment: before the
  # console saves a change (`Admin#update` refuses one that would stop the next start) and at the start itself
  # (`Boot.apply` skips a saved value that breaks one, so a bad save degrades the server instead of crash-looping it).
  #
  # Each check names the settings that take part in it. A message names settings and rules, never a value.
  module Checks
    alias Env = Hash(String, String)

    record Check, names : Array(String), run : Proc(Env, String?)

    SSO_NAMES = %w[JOOBQUI_OIDC_ISSUER JOOBQUI_OIDC_CLIENT_ID JOOBQUI_OIDC_CLIENT_SECRET JOOBQUI_OIDC_NAME
      JOOBQUI_OIDC_SCOPES JOOBQUI_OIDC_GROUPS_CLAIM JOOBQUI_OIDC_ROLE_MAP JOOBQUI_OIDC_ALLOWED_DOMAINS
      JOOBQUI_OIDC_AUTO_CREATE JOOBQUI_OIDC_LINK_BY_EMAIL JOOBQUI_OIDC_ONLY]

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
      }),
      Check.new(["JOOBQUI_MFA_REQUIRED_ROLES"], ->(env : Env) {
        begin
          Api::Mfa::Service.required_from_env(env["JOOBQUI_MFA_REQUIRED_ROLES"]?)
          nil
        rescue ArgumentError
          "must list only viewer, operator or admin".as(String?)
        end
      }),
      # An entry the engine would skip is a typo here.
      Check.new(["JOOBQUI_WORKFLOW_ATTRIBUTES"], ->(env : Env) {
        text = env["JOOBQUI_WORKFLOW_ATTRIBUTES"]?.to_s
        entries = text.split(',').map(&.strip).reject(&.empty?)
        entries.size == Api::DeclaredAttributes.parse(text).size ? nil : "every entry must be name:type (types keyword, int, float, bool, time)".as(String?)
      }),
      Check.new(["JOOBQUI_SDK_TOKEN"], ->(env : Env) { sdk_token_problem(env["JOOBQUI_SDK_TOKEN"]?) }),
      Check.new(%w[JOOBQUI_DB_POOL_SIZE JOOBQUI_DB_IDLE_POOL_SIZE], ->(env : Env) {
        pool = env["JOOBQUI_DB_POOL_SIZE"]?.try(&.to_i?) || 20
        idle = env["JOOBQUI_DB_IDLE_POOL_SIZE"]?.try(&.to_i?)
        idle && idle > pool ? "idle PostgreSQL connections (JOOBQUI_DB_IDLE_POOL_SIZE) cannot exceed the pool size (JOOBQUI_DB_POOL_SIZE)".as(String?) : nil
      }),
      # Production refuses to start with verification on and no way to send the mail (boot_checks).
      Check.new(%w[JOOBQUI_REQUIRE_EMAIL_VERIFICATION SMTP_HOST SMTP_USERNAME JOOBQUI_PUBLIC_URL], ->(env : Env) {
        required = env["CRYSTAL_ENV"]?.try(&.strip.downcase) == "production" && on?(env["JOOBQUI_REQUIRE_EMAIL_VERIFICATION"]?)
        ready = EmailService.ready?(env["SMTP_HOST"]?, env["SMTP_USERNAME"]?) && !env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence).nil?
        !required || ready ? nil : "email verification needs SMTP_HOST, SMTP_USERNAME and JOOBQUI_PUBLIC_URL: with it on and mail not set up, production refuses to start".as(String?)
      }),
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
        name = check.names.find { |n| changed.includes?(n) } || changed.first? || check.names.first
        problems[name] = message
      end
      problems
    end

    # Removes from *env* the names in *saved* that make a check fail: for each failing check, its saved names are taken
    # out, and put back when that does not make it pass (then the environment itself is at fault, and the start says so).
    # Returns the names removed.
    def self.drop_failing(env : Env | ENV.class, saved : Array(String)) : Array(String)
      dropped = [] of String
      CHECKS.each do |check|
        next unless check.run.call(env.to_h)
        culprits = check.names.select { |name| saved.includes?(name) && !dropped.includes?(name) && env[name]? }
        next if culprits.empty?
        kept = culprits.to_h { |name| {name, env[name]} }
        culprits.each { |name| env.delete(name) }
        if check.run.call(env.to_h)
          kept.each { |name, value| env[name] = value }
        else
          dropped.concat(culprits)
        end
      end
      dropped
    end
  end
end
