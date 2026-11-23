# 1. Standard Library & Shards
require "base64"
require "crypto/bcrypt/password"
require "crypto/subtle"
require "csv"
require "db"
require "digest/sha256"
require "html"
require "http"
require "http/client"
require "http/cookie"
require "http/headers"
require "http/web_socket"
require "json"
require "log"
require "mime"
require "openssl"
require "openssl/cipher"
require "openssl/hmac"
require "openssl/pkcs5"
require "openssl_ext"
require "random/secure"
require "redis"
require "socket"
require "time"
require "uri"
require "uuid"
require "uuid/json"
require "authly"
require "azu"
require "cql"
require "schema"

# 2. Initializers, Database Schema & CQL Models
require "../initializers/cookies"
require "../models/control_plane"

# 3. Control Plane Core Foundations & Configuration
require "../services/control_plane/tenancy"
require "../services/control_plane/terms"
require "../services/control_plane/terms_acceptances"
require "../services/control_plane/secret_box"
require "../services/control_plane/job_ports"
require "../initializers/control_plane"
require "../services/control_plane/migrations"
require "../services/control_plane/bounded_json"
require "../services/control_plane/schema_registry"

# 4. Shared Primitives (SMTP, API Roles/Audit/MFA/SSO)
require "../services/smtp_client"
require "../services/api/role"
require "../services/api/csv"
require "../services/api/audit"
require "../services/api/mfa/totp"
require "../services/api/notifications/secret_box"
require "../services/api/notifications/egress"
require "../services/api/sso/config"
require "../services/api/sso/jose"
require "../services/api/sso/provider"
require "../services/api/sso/protocol"

# 5. Typed Responses
require "../responses/control_plane/json_response"

# 6. Typed Request Contracts
require "../requests/control_plane/identity_requests"
require "../requests/control_plane/auth_requests"
require "../requests/control_plane/console_requests"
require "../requests/control_plane/licensing_requests"
require "../requests/control_plane/management_requests"

# 7. Identity & Licensing Services
require "../services/identity/settings"
require "../initializers/authly"
require "../services/identity/stores"
require "../services/identity/clients"
require "../endpoints/identity/oauth_endpoints"
require "../services/identity/runtime"
require "../services/licensing/contracts"
require "../services/licensing/plan"
require "../services/licensing/pro_token"
require "../services/licensing/pro_issuer"
require "../services/licensing/ledger"
require "../services/licensing/stripe"
require "../services/licensing/billing"
require "../services/licensing/billing_configuration"
require "../services/licensing/launch_checks"
require "../services/licensing/checkout_mode"
require "../services/licensing/trial_notices"

# 8. Control Plane Domain Services
require "../services/control_plane/postgres"
require "../services/control_plane/durability"
require "../services/control_plane/browser_sessions"
require "../services/control_plane/identity_mfa"
require "../services/control_plane/auth"
require "../services/control_plane/console"
require "../services/control_plane/client_address"
require "../services/control_plane/password_login"
require "../services/control_plane/identity_federation"
require "../services/control_plane/recovery_mail"
require "../services/control_plane/identity_recovery"
require "../services/control_plane/management"
require "../services/control_plane/invitations"
require "../services/control_plane/postgres_management"
require "../services/control_plane/maintenance"

# 9. Channels, Handlers & Endpoints
require "../handlers/static_ui_handler"
require "../handlers/control_plane/auth_handler"
require "../endpoints/control_plane/health_endpoint"
require "../endpoints/control_plane/openapi_endpoint"
require "../endpoints/control_plane/console_endpoints"
require "../endpoints/control_plane/identity_endpoints"
require "../endpoints/control_plane/licensing_endpoints"
require "../endpoints/control_plane/management_endpoints"
require "../handlers/control_plane/http"
require "../services/control_plane/api"

module JoobQUI::ControlPlane
  VERSION = "0.1.0"

  module CLI
    # Serialize account creation shared by bootstrap and member-add.
    ACCOUNT_PROVISIONING_LOCK = 7_426_121_001_i64
    # What `platform:extra-deployments` accepts: Pro sells extras without a product cap, up to the technical ceiling.
    PRO_EXTRAS_RANGE  = "0..#{JoobQUI::Licensing::EXTRA_DEPLOYMENTS_CEILING} for Pro (a ceiling against typos, not a product limit)"
    CREDENTIAL_TABLES = %w[control_tokens control_sessions control_browser_sessions licensed_access_tokens]
    COMMANDS          = %w[serve doctor migrate openapi bootstrap platform:grant-license platform:clear-override platform:pro-key-ttl platform:instance-limit platform:extra-deployments platform:revoke-pro platform:restore-pro billing:attach-customer token token-revoke session member-add account-password sessions-revoke-all client-create client-rotate client-revoke deployment-auth-protocol account-mfa-reset]

    def self.run(args : Array(String), stdout : IO = STDOUT, err : IO = STDERR) : Int32
      # A platform may run "joobqui-control-plane migrate" as arguments of the image's ENTRYPOINT, which is already this
      # program: the first word is then the program's own name, not a command.
      args = args[1..] if %w[joobqui-control-plane joobqui].includes?(args.first?)
      command = args.first? || "serve"
      return healthcheck if command == "healthcheck"
      if command == "version"
        stdout.puts({joobqui: VERSION, azu: Azu::VERSION, crystal: Crystal::VERSION}.to_json)
        return 0
      end
      if command == "openapi"
        stdout.puts ControlPlane.openapi_document.to_json(pretty: true)
        return 0
      end
      unless COMMANDS.includes?(command)
        err.puts "Usage: joobqui serve|doctor|migrate|version|bootstrap SLUG NAME EMAIL USERNAME|platform:grant-license ORG TIER [DAYS]|platform:clear-override ORG|platform:pro-key-ttl ORG DAYS|platform:instance-limit ORG N|platform:extra-deployments ORG N|platform:revoke-pro DEPLOYMENT|platform:restore-pro DEPLOYMENT|billing:attach-customer ORG CUSTOMER_ID|token ORGANIZATION_UUID ACCOUNT_ID [ENVIRONMENT_UUID]|token-revoke|session ACCOUNT_ID|member-add ORGANIZATION_UUID EMAIL USERNAME ROLE|account-password ACCOUNT_ID|sessions-revoke-all"
        return 1
      end
      config = Configuration.new(serving: command == "serve")
      DB.open(config.database_url) do |db|
        raise ArgumentError.new("Run migrate first") unless %w[migrate doctor].includes?(command) || Migrations.ready?(db)
        identity = Identity::Settings.enabled? && !%w[migrate doctor].includes?(command) ? Identity::Runtime.new(db, Identity::Settings.new) : nil
        case command
        when "migrate"
          Migrations.run(db)
          stdout.puts "Database migrations complete."
        when "doctor"
          return doctor(db, stdout)
        when "bootstrap"
          raise ArgumentError.new("bootstrap needs ORGANIZATION_SLUG ORGANIZATION_NAME EMAIL USERNAME") unless args.size == 5
          raise ArgumentError.new("Run migrate first") unless Migrations.ready?(db)
          bootstrap(db, args[1], args[2], args[3], args[4])
          row = db.query_one("SELECT o.id,a.id FROM organizations o JOIN organization_memberships m ON m.organization_id=o.id JOIN accounts a ON a.id=m.account_id WHERE o.slug=$1 AND a.email=$2", args[1], args[3].strip.downcase, as: {UUID, Int64})
          stdout.puts({organization_id: row[0].to_s, account_id: row[1]}.to_json)
        when "platform:grant-license"
          platform_grant_license(db, args, stdout)
        when "platform:clear-override"
          raise ArgumentError.new("platform:clear-override requires ORGANIZATION_UUID") unless args.size == 2
          cleared = JoobQUI::Licensing::Ledger.new(db).platform_clear_override(UUID.new(args[1]), platform_actor)
          stdout.puts(cleared ? "Manual licence removed; Stripe evidence decides from now on." : "No manual licence on that organization.")
        when "platform:pro-key-ttl"
          raise ArgumentError.new("platform:pro-key-ttl requires ORGANIZATION_UUID DAYS (or 'default' to clear)") unless args.size == 3
          days = args[2].downcase.in?("default", "clear", "none") ? nil : args[2].to_i? || raise ArgumentError.new("DAYS must be 1..3650 or 'default'")
          JoobQUI::Licensing::Ledger.new(db).platform_set_pro_key_ttl(UUID.new(args[1]), days, platform_actor)
          stdout.puts({organization_id: args[1], pro_key_ttl_days: days}.to_json)
        when "platform:instance-limit"
          raise ArgumentError.new("platform:instance-limit requires ORGANIZATION_UUID N (0 = unlimited, or 'default' for the tier's)") unless args.size == 3
          limit = args[2].downcase.in?("default", "clear", "none") ? nil : args[2].to_i? || raise ArgumentError.new("N must be 0..1000 or 'default'")
          JoobQUI::Licensing::Ledger.new(db).platform_set_instance_limit(UUID.new(args[1]), limit, platform_actor)
          stdout.puts({organization_id: args[1], max_instances: limit}.to_json)
        when "platform:extra-deployments"
          raise ArgumentError.new("platform:extra-deployments requires ORGANIZATION_UUID N (#{PRO_EXTRAS_RANGE})") unless args.size == 3
          extra = args[2].to_i? || raise ArgumentError.new("N must be #{PRO_EXTRAS_RANGE}")
          granted = JoobQUI::Licensing::Ledger.new(db).platform_set_extra_deployments(UUID.new(args[1]), extra, platform_actor)
          stdout.puts({organization_id: args[1], extra_deployments: granted[:extra_deployments], max_deployments: granted[:max_deployments]}.to_json)
        when "platform:revoke-pro"
          raise ArgumentError.new("platform:revoke-pro requires DEPLOYMENT_UUID") unless args.size == 2
          JoobQUI::Licensing::Ledger.new(db).platform_set_pro_revoked(UUID.new(args[1]), true, platform_actor)
          stdout.puts({deployment_id: args[1], pro_revoked: true}.to_json)
        when "platform:restore-pro"
          raise ArgumentError.new("platform:restore-pro requires DEPLOYMENT_UUID") unless args.size == 2
          JoobQUI::Licensing::Ledger.new(db).platform_set_pro_revoked(UUID.new(args[1]), false, platform_actor)
          stdout.puts({deployment_id: args[1], pro_revoked: false}.to_json)
        when "billing:attach-customer"
          raise ArgumentError.new("billing:attach-customer requires ORGANIZATION_UUID CUSTOMER_ID (cus_...)") unless args.size == 3
          JoobQUI::Licensing::Ledger.new(db).platform_attach_customer(UUID.new(args[1]), args[2], platform_actor)
          stdout.puts "Stripe customer attached. The next licensing read or webhook verifies its subscription."
        when "member-add"
          member_add(db, args, stdout)
        when "account-mfa-reset"
          account_mfa_reset(db, args, identity, stdout)
        when "account-password"
          account_password(db, args, stdout)
        when "sessions-revoke-all"
          sessions_revoke_all(db, stdout)
        when "client-create"
          service = identity || raise ArgumentError.new("Enable Authly before creating clients")
          raise ArgumentError.new("client-create NAME SCOPES [ORGANIZATION_UUID ACCOUNT_ID [ENVIRONMENT_UUID]]") unless [3, 5, 6].includes?(args.size)
          client, secret = service.clients.create(args[1], args[3]?.try { |s| UUID.new(s) }, args[4]?.try(&.to_i64), args[5]?.try { |s| UUID.new(s) }, args[2])
          stdout.puts({client_id: client.id, client_secret: secret, scopes: client.scopes, token_url: "#{service.settings.issuer}/oauth/token"}.to_json)
        when "client-rotate", "client-revoke"
          service = identity || raise ArgumentError.new("Enable Authly before managing clients")
          raise ArgumentError.new("client-rotate|client-revoke CLIENT_UUID [ORGANIZATION_UUID]") unless (2..3).includes?(args.size)
          id, org = UUID.new(args[1]), args[2]?.try { |s| UUID.new(s) }
          if command == "client-rotate"
            stdout.puts({client_id: id, client_secret: service.clients.rotate(id, org)}.to_json)
          else
            service.clients.revoke(id, org)
            stdout.puts "Client revoked."
          end
        when "deployment-auth-protocol"
          deployment_auth_protocol(db, args, identity, stdout)
        when "session"
          raise ArgumentError.new("Use password login with Authly") if identity
          raise ArgumentError.new("session requires ACCOUNT_ID") unless args.size == 2
          stdout.puts PostgresSessions.new(db).issue(args[1].to_i64)
        when "token"
          raise ArgumentError.new("Use client-create with Authly") if identity
          raise ArgumentError.new("token requires ORGANIZATION_UUID ACCOUNT_ID [ENVIRONMENT_UUID]") unless (3..4).includes?(args.size)
          stdout.puts PostgresAuthenticator.new(db).issue(UUID.new(args[1]), args[2].to_i64, args[3]?.try { |id| UUID.new(id) })
        when "token-revoke"
          PostgresAuthenticator.new(db).revoke(Configuration.secret(ENV, "JOOBQUI_REVOKE_TOKEN"))
          stdout.puts "Token revoked."
        when "serve"
          serve(db, config, identity)
        end
      end
      0
    rescue ex : JoobQUI::Licensing::Failure
      err.puts({event: "licensing_configuration_error", code: ex.code}.to_json)
      1
    rescue ex : ArgumentError | SecretBox::Invalid
      # These messages are application-owned and contain configuration names only.
      err.puts({event: "configuration_error", message: ex.message}.to_json)
      1
    rescue ex
      err.puts({event: "operation_failed", error_type: ex.class.name, hint: "Check PostgreSQL availability, migration status and configured secrets."}.to_json)
      1
    end

    def self.bootstrap(db : DB::Database, slug : String, name : String, email : String, username : String) : Nil
      email = email.strip.downcase
      raise ArgumentError.new("Invalid administrator email or username") unless email.includes?('@') && email.size <= 254 && (1..100).includes?(username.size)
      # Serialized bootstrap avoids granting unexpected memberships on races.
      db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock($1)", ACCOUNT_PROVISIONING_LOCK)
        org = c.query_one?("SELECT id FROM organizations WHERE slug=$1", slug, as: UUID)
        if org
          # Repeating an existing bootstrap is safe; joining a different account
          # to an existing organization requires a future authorized admin API.
          account = c.query_one?("SELECT id FROM accounts WHERE email=$1 AND active=true", email, as: Int64)
          raise ArgumentError.new("Organization already exists; bootstrap cannot add administrators") unless account && c.query_one?("SELECT account_id FROM organization_memberships WHERE organization_id=$1 AND account_id=$2 AND role='admin'", org, account, as: Int64)
          next
        end
        account = find_or_create_active_account(c, email, username, "Bootstrap password must be 12..72 bytes")
        c.exec("UPDATE accounts SET platform_admin=true WHERE id=$1", account)
        org = UUID.random
        c.exec("INSERT INTO organizations(id,slug,name) VALUES ($1,$2,$3)", org, slug, name)
        c.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES ($1,$2,'admin')", org, account)
        c.exec(
          "INSERT INTO billing_accounts(organization_id,customer_id,state,tier,max_users,max_deployments,sso_allowed,manual_override,paid_until,verified_at) " \
          "VALUES ($1, $2, 'active', 'enterprise', 0, 100, true, true, now()+interval '100 years', now()) " \
          "ON CONFLICT(organization_id) DO UPDATE SET tier='enterprise',state='active',manual_override=true,max_users=0,max_deployments=100,sso_allowed=true,paid_until=now()+interval '100 years'",
          org, JoobQUI::Licensing::Ledger.manual_customer(org)
        )
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,$2,'organization.bootstrap','success')", org, "account:#{account}")
      end
    end

    # Platform commands run on the machine with no sign-in: the audit row names the operating system user who ran them,
    # as the self-hosted tasks do (`cli:platform:alice`), so a shared shell is not one anonymous actor.
    def self.platform_actor : String
      user = (ENV["USER"]?.presence || ENV["LOGNAME"]?.presence || "unknown").gsub(/[^A-Za-z0-9_.-]/, "_")[0, 32]
      "cli:platform:#{user}"
    end

    private def self.platform_grant_license(db : DB::Database, args : Array(String), stdout : IO) : Nil
      raise ArgumentError.new("platform:grant-license requires ORGANIZATION_UUID TIER [DAYS]") unless (3..4).includes?(args.size)
      org = UUID.new(args[1])
      tier_str = args[2].downcase
      tier = JoobQUI::Licensing::Tier.parse?(tier_str) || raise ArgumentError.new("Invalid tier: #{tier_str}. Allowed: pro, enterprise")
      days = args[3]?.try(&.to_i) || 365
      raise ArgumentError.new("DAYS must be 1..36500") unless (1..36500).includes?(days)

      db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock($1)", ACCOUNT_PROVISIONING_LOCK)
        raise ArgumentError.new("Organization not found") unless c.query_one?("SELECT id FROM organizations WHERE id=$1", org, as: UUID)

        paid_until = Time.utc + days.days
        max_users = tier.default_max_users
        max_deployments = tier.default_max_deployments
        sso_allowed = tier.sso_allowed?

        c.exec(
          "INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, verified_at) " \
          "VALUES ($1, $2, 'active', $3, $4, $5, $6, true, $7, now()) " \
          "ON CONFLICT(organization_id) DO UPDATE SET " \
          "state='active', tier=EXCLUDED.tier, max_users=EXCLUDED.max_users, " \
          "max_deployments=EXCLUDED.max_deployments + CASE WHEN $8 THEN billing_accounts.extra_deployments ELSE 0 END, " \
          "sso_allowed=EXCLUDED.sso_allowed, manual_override=true, paid_until=EXCLUDED.paid_until, verified_at=now()",
          org, JoobQUI::Licensing::Ledger.manual_customer(org), tier.to_s.downcase, max_users, max_deployments, sso_allowed, paid_until, tier.sells_extra_deployments?
        )
        c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'license.override', $3)", org, platform_actor, tier.to_s.downcase)
      end

      stdout.puts({
        organization_id: org.to_s,
        tier:            tier.to_s.downcase,
        state:           "active",
        manual_override: true,
        paid_until:      (Time.utc + days.days).to_rfc3339,
      }.to_json)
    end

    private def self.healthcheck : Int32
      client = HTTP::Client.new("127.0.0.1", (ENV["PORT"]? || "4000").to_i)
      client.connect_timeout = 2.seconds
      client.read_timeout = 2.seconds
      begin
        client.get("/health/live").status_code == 200 ? 0 : 1
      ensure
        client.close
      end
    end

    private def self.doctor(db : DB::Database, stdout : IO, env = ENV) : Int32
      db.query_one("SELECT 1", as: Int32)
      ready = Migrations.ready?(db)
      # Reads the identity settings (and their key files) without starting anything, so a missing or wrong key is
      # reported here rather than by the first licence key minted.
      identity = Identity::Settings.enabled?(env) ? Identity::Settings.new(env, track_current: false) : nil
      billing = JoobQUI::Licensing::BillingConfiguration.configured?(env) ? JoobQUI::Licensing::BillingConfiguration.from_env(env, identity.try(&.issuer)) : nil
      stdout.puts({
        configuration: "valid",
        postgres:      "reachable",
        schema:        ready ? "current" : "migration_required",
        identity:      identity ? "configured" : "disabled",
        issuer:        identity.try(&.issuer),
        billing:       billing ? (billing.live? ? "live" : "test") : "disabled",
        tiers:         billing.try(&.prices.keys),
        signup:        env["JOOBQUI_SIGNUP_POLICY"]? || "closed",
      }.to_json)
      ready ? 0 : 1
    end

    private def self.member_add(db : DB::Database, args : Array(String), stdout : IO) : Nil
      raise ArgumentError.new("member-add requires ORGANIZATION_UUID EMAIL USERNAME [ROLE]") unless (4..5).includes?(args.size)
      org = UUID.new(args[1])
      email = args[2].strip.downcase
      role = args[4]? || "admin"
      raise ArgumentError.new("ROLE must be viewer, operator or admin") unless %w[viewer operator admin].includes?(role)
      raise ArgumentError.new("Invalid email or username") unless email.includes?('@') && email.bytesize <= 254 && (1..100).includes?(args[3].bytesize)
      db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock($1)", ACCOUNT_PROVISIONING_LOCK)
        raise ArgumentError.new("Organization not found") unless c.query_one?("SELECT id FROM organizations WHERE id=$1", org, as: UUID)
        account = find_or_create_active_account(c, email, args[3], "Password must be 12..72 bytes")
        c.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES ($1,$2,$3) ON CONFLICT(organization_id,account_id) DO UPDATE SET role=EXCLUDED.role,role_locked=true", org, account, role)
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'deployment-operator','membership.grant','success')", org)
      end
      stdout.puts "Membership saved."
    end

    private def self.account_mfa_reset(db : DB::Database, args : Array(String), identity : Identity::Runtime?, stdout : IO) : Nil
      raise ArgumentError.new("account-mfa-reset requires ACCOUNT_ID and Authly") unless args.size == 2 && identity
      account = args[1].to_i64
      db.transaction do |tx|
        c = tx.connection
        raise ArgumentError.new("Account not found") unless c.exec("UPDATE accounts SET mfa_enabled=false WHERE id=$1", account).rows_affected == 1
        c.exec("DELETE FROM authly_factors WHERE account_id=$1", account)
        c.exec("DELETE FROM authly_recovery_codes WHERE account_id=$1", account)
        revoke_account_tokens(c, account)
        c.exec("UPDATE authly_clients SET revoked_at=now(),revision=revision+1 WHERE account_id=$1", account)
        c.exec("DELETE FROM licensed_oauth_codes WHERE account_id=$1", account)
        c.exec("DELETE FROM authly_states WHERE payload->>'account_id'=$1", account.to_s)
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT organization_id,'deployment-operator','account.mfa.reset','success' FROM organization_memberships WHERE account_id=$1", account)
      end
      stdout.puts "MFA reset; existing credentials revoked. Required enrollment applies on the next sign-in."
    end

    private def self.account_password(db : DB::Database, args : Array(String), stdout : IO) : Nil
      raise ArgumentError.new("account-password requires ACCOUNT_ID") unless args.size == 2
      password = Configuration.secret(ENV, "JOOBQUI_RESET_PASSWORD")
      raise ArgumentError.new("Password must be 12..72 bytes") unless (12..72).includes?(password.bytesize)
      account = args[1].to_i64
      db.transaction do |tx|
        c = tx.connection
        raise ArgumentError.new("Account not found") unless c.exec("UPDATE accounts SET password_hash=$2 WHERE id=$1", account, Crypto::Bcrypt::Password.create(password).to_s).rows_affected == 1
        revoke_account_tokens(c, account)
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT organization_id,'deployment-operator','account.password.reset','success' FROM organization_memberships WHERE account_id=$1", account)
      end
      stdout.puts "Password changed; existing sessions and tokens revoked."
    end

    private def self.sessions_revoke_all(db : DB::Database, stdout : IO) : Nil
      db.transaction do |tx|
        c = tx.connection
        CREDENTIAL_TABLES.each { |table| c.exec("UPDATE #{table} SET revoked_at=now() WHERE revoked_at IS NULL") }
        c.exec("DELETE FROM licensed_oauth_codes")
        c.exec("UPDATE authly_clients SET revoked_at=now(),revision=revision+1")
        c.exec("DELETE FROM authly_states")
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT id,'deployment-operator','security.sessions.revoke_all','success' FROM organizations")
      end
      stdout.puts "All sessions and access tokens revoked."
    end

    private def self.deployment_auth_protocol(db : DB::Database, args : Array(String), identity : Identity::Runtime?, stdout : IO) : Nil
      raise ArgumentError.new("deployment-auth-protocol DEPLOYMENT_UUID legacy|authly") unless args.size == 3 && %w[legacy authly].includes?(args[2])
      raise ArgumentError.new("Enable Authly first") unless identity
      raise ArgumentError.new("Legacy authentication has retired") if args[2] == "legacy" && identity.settings.mode == "authly"
      db.transaction do |tx|
        c = tx.connection
        org = c.query_one?("UPDATE licensed_deployments SET auth_protocol=$2 WHERE id=$1 AND disabled_at IS NULL RETURNING organization_id", UUID.new(args[1]), args[2], as: UUID) || raise ArgumentError.new("Deployment not found")
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES($1,'deployment-operator','deployment.auth_protocol',$2)", org, args[2])
      end
      stdout.puts "Deployment protocol saved. Upgrade its binary before selecting authly."
    end

    private def self.find_or_create_active_account(c : DB::Connection, email : String, username : String, password_error : String) : Int64
      found = c.query_one?("SELECT id, email_verified FROM accounts WHERE email=$1 AND active=true", email, as: {Int64, Bool})
      # An account nobody proved the address of may belong to someone who signed up with another person's address.
      raise ArgumentError.new("Account #{email} has not verified its address yet") if found && !found[1]
      return found[0] if found

      password = Configuration.secret(ENV, "JOOBQUI_BOOTSTRAP_PASSWORD")
      raise ArgumentError.new(password_error) unless (12..72).includes?(password.bytesize)
      c.query_one("INSERT INTO accounts(email,username,password_hash,active) VALUES ($1,$2,$3,true) RETURNING id", email, username, Crypto::Bcrypt::Password.create(password).to_s, as: Int64)
    end

    private def self.revoke_account_tokens(c : DB::Connection, account_id : Int64) : Nil
      CREDENTIAL_TABLES.each do |table|
        c.exec("UPDATE #{table} SET revoked_at=now() WHERE account_id=$1 AND revoked_at IS NULL", account_id)
      end
    end

    # In production, without `JOOBQUI_CLIENT_IP_HEADER`, every caller behind a reverse proxy has the proxy's address:
    # the per-address rate limits (sign-in, the connect flows, the OAuth back channel) then put everyone in one bucket.
    def self.client_ip_warning(env) : String?
      return nil unless JoobQUI::Licensing::ProSigningKey.production?(env)
      return JoobQUI::ClientIp.count_warning(env["JOOBQUI_TRUSTED_PROXIES"]?) if env["JOOBQUI_CLIENT_IP_HEADER"]?.try(&.strip.presence)
      return nil if env["JOOBQUI_CLIENT_IP_HEADER"]?.try(&.strip.presence)
      "JOOBQUI_CLIENT_IP_HEADER is not set: behind a reverse proxy every caller then counts as one address for rate limiting (sign-in, connecting servers, enrollment tokens, OAuth). Set it to the header your proxy sets (Fly-Client-IP, X-Real-IP...), or ignore this if clients connect directly."
    end

    private def self.serve(db : DB::Database, config : Configuration, identity : Identity::Runtime?) : Nil
      raise ArgumentError.new("Schema is not current; run migrate before serve") unless Migrations.ready?(db)
      refusals = JoobQUI::Licensing::LaunchChecks.refusals(ENV)
      raise ArgumentError.new("Not ready to take payments on a live Stripe key: #{refusals.join("; ")}") unless refusals.empty?
      formatter = Log::Formatter.new do |entry, io|
        io << {time: entry.timestamp.to_rfc3339, level: entry.severity.to_s.downcase, event: entry.message}.to_json
      end
      # LOG_LEVEL (default warn): info lines are routine; set LOG_LEVEL=info to see them while debugging.
      level = Log::Severity.parse?(ENV["LOG_LEVEL"]? || "warn") || Log::Severity::Warn
      Log.setup(level, Log::IOBackend.new(formatter: formatter))
      if warning = client_ip_warning(ENV)
        Log.warn { warning }
      end
      app = Azu::App.new
      app.config.port = config.port
      app.config.host = ENV["HOST"]? || "0.0.0.0"
      limits = PostgresRateLimits.new(db)
      directory = ConsoleDirectory.new(PostgresOrganizationsReader.new(db))
      sessions = PostgresBrowserSessions.new(db, identity)
      ControlPlane.register_api(app)
      # Members join by a mailed invitation; without Authly (no issuer to link to) or SMTP, inviting answers 503.
      invitations = identity.try { |runtime| Invitations.from_env(db, runtime.settings.issuer, limits, ENV) }
      ControlPlane.register_management(app, TenantManagement.new(PostgresManagement.new(db, invitations), limits), invitations, limits)
      ControlPlane.register_console(app, directory, sessions)
      mfa = identity && identity.settings.issue? ? IdentityMfa.new(db, limits, Api::Notifications::SecretBox.new(Identity::Settings.secret(ENV, "JOOBQUI_SECRETS_KEY"))) : nil
      recovery = identity ? IdentityRecovery.new(db, identity, limits) : nil
      # Self-service sign-up follows JOOBQUI_SIGNUP_POLICY (closed unless `open`); without Authly it is closed.
      login = PasswordLogin.new(db, limits, directory, sessions, mfa, recovery)
      if identity
        federation = mfa ? IdentityFederation.new(db, identity, limits, login, mfa) : nil
        ControlPlane.register_identity(app, db, identity, limits, mfa, login, federation, recovery)
      else
        app.routes do
          endpoint LegacyCapabilitiesEndpoint.new(false)
        end
      end
      app.routes do
        endpoint CustomerSignUpEndpoint.new(login)
        endpoint PasswordLoginEndpoint.new(login)
        endpoint PasswordLoginMfaEndpoint.new(login, mfa) if mfa
      end
      billing = ControlPlane.register_licensing(app, db, limits, identity)
      # The trial mails that are due by date (three days before the end, and at the end): looked for every hour.
      trial_notices = identity.try { |runtime| JoobQUI::Licensing::TrialNotices.new(db, JoobQUI::Licensing::LicenceNotices.from_env(db, runtime.settings.issuer, ENV)) }
      trial_notices.try(&.start)
      # Every minute: re-read the subscriptions whose Stripe evidence is older than 6 hours (a missed webhook).
      maintenance = Maintenance.new(db, -> { billing.try(&.reconcile_stale); nil })
      maintenance.start
      begin
        auth = PostgresAuthenticator.new(db, identity)
        handlers = ControlPlane.api_handlers(PostgresReadiness.new(db), config.metrics_token, auth)
        app.start(handlers)
      ensure
        maintenance.stop
        trial_notices.try(&.stop)
      end
    end
  end
end
