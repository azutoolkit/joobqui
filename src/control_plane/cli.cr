require "./alert_evaluator"
require "./postgres_management"
require "crypto/bcrypt/password"
require "http/client"
require "./config"
require "./postgres"
require "./migrations"
require "./api"
require "./maintenance"
require "./postgres_onboarding"
require "./console"
require "./licensing_http"
require "./password_login"

module JoobQUI::ControlPlane
  VERSION = "0.1.0"

  module CLI
    # Serialize account creation shared by bootstrap and member-add.
    ACCOUNT_PROVISIONING_LOCK = 7_426_121_001_i64

    def self.run(args : Array(String), stdout : IO = STDOUT, err : IO = STDERR) : Int32
      command = args.first? || "serve"
      if command == "healthcheck"
        client = HTTP::Client.new("127.0.0.1", (ENV["PORT"]? || "4000").to_i)
        client.connect_timeout = 2.seconds
        client.read_timeout = 2.seconds
        begin
          return client.get("/health/live").status_code == 200 ? 0 : 1
        ensure
          client.close
        end
      end
      if command == "version"
        stdout.puts({joobqui: VERSION, azu: Azu::VERSION, crystal: Crystal::VERSION}.to_json)
        return 0
      end
      unless %w[serve doctor migrate bootstrap register-service token token-revoke session member-add account-password sessions-revoke-all].includes?(command)
        err.puts "Usage: joobqui serve|doctor|migrate|version|bootstrap SLUG NAME EMAIL USERNAME|register-service ORGANIZATION_UUID SLUG NAME|token ORGANIZATION_UUID ACCOUNT_ID [ENVIRONMENT_UUID]|token-revoke|session ACCOUNT_ID|member-add ORGANIZATION_UUID EMAIL USERNAME ROLE|account-password ACCOUNT_ID|sessions-revoke-all"
        return 1
      end
      config = Configuration.new
      DB.open(config.database_url) do |db|
        raise ArgumentError.new("Run migrate first") unless %w[migrate doctor].includes?(command) || Migrations.ready?(db)
        case command
        when "migrate"
          Migrations.run(db)
          stdout.puts "Database migrations complete."
        when "doctor"
          db.query_one("SELECT 1", as: Int32)
          ready = Migrations.ready?(db)
          ControlPlane.register_licensing(Azu::App.new, db, PostgresRateLimits.new(db))
          stdout.puts({configuration: "valid", postgres: "reachable", schema: ready ? "current" : "migration_required", customer_redis: "not_required", billing: (ENV.has_key?("JOOBQUI_STRIPE_SECRET_KEY") || ENV.has_key?("JOOBQUI_STRIPE_SECRET_KEY_FILE")) ? "configured" : "disabled"}.to_json)
          return ready ? 0 : 1
        when "bootstrap"
          raise ArgumentError.new("bootstrap needs ORGANIZATION_SLUG ORGANIZATION_NAME EMAIL USERNAME") unless args.size == 5
          raise ArgumentError.new("Run migrate first") unless Migrations.ready?(db)
          bootstrap(db, args[1], args[2], args[3], args[4])
          row = db.query_one("SELECT o.id,a.id FROM organizations o JOIN organization_memberships m ON m.organization_id=o.id JOIN accounts a ON a.id=m.account_id WHERE o.slug=$1 AND a.email=$2", args[1], args[3].strip.downcase, as: {UUID, Int64})
          stdout.puts({organization_id: row[0].to_s, account_id: row[1]}.to_json)
        when "register-service"
          raise ArgumentError.new("register-service requires ORGANIZATION_UUID SLUG NAME") unless args.size == 4
          org = UUID.new(args[1])
          raise ArgumentError.new("Invalid environment slug or name") unless /\A[a-z0-9][a-z0-9-]{0,62}\z/.matches?(args[2]) && (1..100).includes?(args[3].bytesize)
          raise ArgumentError.new("Organization not found") unless db.query_one?("SELECT id FROM organizations WHERE id=$1", org, as: UUID)
          environment = PostgresControlState.new(db, config.box).environments.create(org, args[2], args[3], "operations-service")
          stdout.puts({organization_id: org, environment_id: environment.id, status: "pending_service_configuration"}.to_json)
        when "member-add"
          raise ArgumentError.new("member-add requires ORGANIZATION_UUID EMAIL USERNAME viewer|operator|admin") unless args.size == 5
          role = JoobQPro::Tenancy::Role.parse(args[4])
          org = UUID.new(args[1])
          email = args[2].strip.downcase
          raise ArgumentError.new("Invalid email or username") unless email.includes?('@') && email.bytesize <= 254 && (1..100).includes?(args[3].bytesize)
          db.transaction do |tx|
            c = tx.connection
            c.exec("SELECT pg_advisory_xact_lock($1)", ACCOUNT_PROVISIONING_LOCK)
            raise ArgumentError.new("Organization not found") unless c.query_one?("SELECT id FROM organizations WHERE id=$1", org, as: UUID)
            account = c.query_one?("SELECT id FROM accounts WHERE email=$1 AND active=true", email, as: Int64)
            unless account
              password = Configuration.secret(ENV, "JOOBQUI_BOOTSTRAP_PASSWORD")
              raise ArgumentError.new("Password must be 12..72 bytes") unless (12..72).includes?(password.bytesize)
              account = c.query_one("INSERT INTO accounts(email,username,password_hash,active) VALUES ($1,$2,$3,true) RETURNING id", email, args[3], Crypto::Bcrypt::Password.create(password).to_s, as: Int64)
            end
            c.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES ($1,$2,$3) ON CONFLICT(organization_id,account_id) DO UPDATE SET role=EXCLUDED.role", org, account, role.to_s.downcase)
            c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'deployment-operator','membership.grant','success')", org)
          end
          stdout.puts "Membership saved."
        when "account-password"
          raise ArgumentError.new("account-password requires ACCOUNT_ID") unless args.size == 2
          password = Configuration.secret(ENV, "JOOBQUI_RESET_PASSWORD")
          raise ArgumentError.new("Password must be 12..72 bytes") unless (12..72).includes?(password.bytesize)
          account = args[1].to_i64
          db.transaction do |tx|
            c = tx.connection
            raise ArgumentError.new("Account not found") unless c.exec("UPDATE accounts SET password_hash=$2 WHERE id=$1", account, Crypto::Bcrypt::Password.create(password).to_s).rows_affected == 1
            %w[control_tokens control_sessions control_browser_sessions licensed_access_tokens].each { |table| c.exec("UPDATE #{table} SET revoked_at=now() WHERE account_id=$1 AND revoked_at IS NULL", account) }
            c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT organization_id,'deployment-operator','account.password.reset','success' FROM organization_memberships WHERE account_id=$1", account)
          end
          stdout.puts "Password changed; existing sessions and tokens revoked."
        when "sessions-revoke-all"
          db.transaction do |tx|
            %w[control_tokens control_sessions control_browser_sessions licensed_access_tokens].each { |table| tx.connection.exec("UPDATE #{table} SET revoked_at=now() WHERE revoked_at IS NULL") }
            tx.connection.exec("DELETE FROM licensed_oauth_codes")
            tx.connection.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT id,'deployment-operator','security.sessions.revoke_all','success' FROM organizations")
          end
          stdout.puts "All sessions and access tokens revoked."
        when "session"
          raise ArgumentError.new("session requires ACCOUNT_ID") unless args.size == 2
          stdout.puts PostgresSessions.new(db).issue(args[1].to_i64)
        when "token"
          raise ArgumentError.new("token requires ORGANIZATION_UUID ACCOUNT_ID [ENVIRONMENT_UUID]") unless (3..4).includes?(args.size)
          stdout.puts PostgresAuthenticator.new(db).issue(UUID.new(args[1]), args[2].to_i64, args[3]?.try { |id| UUID.new(id) })
        when "token-revoke"
          PostgresAuthenticator.new(db).revoke(Configuration.secret(ENV, "JOOBQUI_REVOKE_TOKEN"))
          stdout.puts "Token revoked."
        when "serve"
          raise ArgumentError.new("Schema is not current; run migrate before serve") unless Migrations.ready?(db)
          formatter = Log::Formatter.new do |entry, io|
            io << {time: entry.timestamp.to_rfc3339, level: entry.severity.to_s.downcase, event: entry.message}.to_json
          end
          Log.setup(:info, Log::IOBackend.new(formatter: formatter))
          app = Azu::App.new
          app.config.port = config.port
          app.config.host = ENV["HOST"]? || "0.0.0.0"
          state = PostgresControlState.new(db, config.box)
          provider = RedisStoreProvider.new(config.box, limits: config.redis_limits)
          services = OperationsServices.new
          probe = RedisHealthProbe.new(PooledProbeConnections.new(provider), provider.telemetry, config.redis_limits.polling)
          onboarding = EnvironmentOnboarding.new(state.environments, PostgresEnvironmentRegistration.new(db, config.box), SealedCredentialReader.new(config.box), probe, PooledRetirement.new(provider), PostgresRateLimits.new(db), state.audit)
          ControlPlane.register_api(app, SubmitJob.new(state.idempotency, PostgresRateLimits.new(db), state.audit), onboarding)
          ControlPlane.register_management(app, TenantManagement.new(PostgresManagement.new(db), PostgresRateLimits.new(db)))
          ControlPlane.register_operations(app, TenantOperations.new(PostgresRateLimits.new(db), state.audit, state.idempotency))
          ControlPlane.register_console(app, ConsoleDirectory.new(PostgresOrganizationsReader.new(db), state.environments), FleetTelemetry.new(OperationsFleetReader.new(services, RedisFleetReader.new(provider)), PostgresRateLimits.new(db), config.redis_limits.polling), PostgresBrowserSessions.new(db))
          app.router.post "/auth/login", PasswordLoginEndpoint.new(PasswordLogin.new(db, PostgresRateLimits.new(db), ConsoleDirectory.new(PostgresOrganizationsReader.new(db), state.environments), PostgresBrowserSessions.new(db)))
          ControlPlane.register_licensing(app, db, PostgresRateLimits.new(db))
          alerts = AlertEvaluator.new(PostgresAlertObservations.new(db), state.environments, provider, state.leadership)
          maintenance = Maintenance.new(db, -> { provider.sweep; alerts.tick })
          maintenance.start
          begin
            auth = PostgresAuthenticator.new(db)
            gateway = OperationsGateway.new(services, state.environments, auth, state.audit)
            app.start(ControlPlane.api_handlers(PostgresReadiness.new(db), config.metrics_token, auth, state.environments, provider, PostgresConnectionMetrics.new(db, provider.telemetry), gateway))
          ensure
            maintenance.stop
            provider.close
          end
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
        account = c.query_one?("SELECT id FROM accounts WHERE email=$1 AND active=true", email, as: Int64)
        if org
          # Repeating an existing bootstrap is safe; joining a different account
          # to an existing organization requires a future authorized admin API.
          raise ArgumentError.new("Organization already exists; bootstrap cannot add administrators") unless account && c.query_one?("SELECT account_id FROM organization_memberships WHERE organization_id=$1 AND account_id=$2 AND role='admin'", org, account, as: Int64)
          next
        end
        unless account
          password = Configuration.secret(ENV, "JOOBQUI_BOOTSTRAP_PASSWORD")
          raise ArgumentError.new("Bootstrap password must be 12..72 bytes") unless (12..72).includes?(password.bytesize)
          account = c.query_one("INSERT INTO accounts(email,username,password_hash,active) VALUES ($1,$2,$3,true) RETURNING id", email, username, Crypto::Bcrypt::Password.create(password).to_s, as: Int64)
        end
        org = UUID.random
        c.exec("INSERT INTO organizations(id,slug,name) VALUES ($1,$2,$3)", org, slug, name)
        c.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES ($1,$2,'admin')", org, account)
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,$2,'organization.bootstrap','success')", org, "account:#{account}")
      end
    end
  end
end
