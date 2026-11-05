module JoobQUI::Licensing
  # One bounded control-plane pool. All ownership predicates are explicit;
  # the customer Redis connection never participates in identity or billing.
  class Ledger < LicenseStore
    alias Records = JoobQUI::ControlPlane::Records

    getter db : DB::Database
    getter identity_runtime : JoobQUI::Identity::Runtime

    # A billing row made by hand (bootstrap, platform:grant-license, a platform override) has no Stripe customer yet.
    MANUAL_CUSTOMER_PREFIX = "manual:"

    getter grace_days : Int32

    def initialize(@db : DB::Database, @max_deployments : Int32 = 1, identity : JoobQUI::Identity::Runtime? = nil, @grace_days : Int32 = 7)
      raise Failure.new(503, "invalid_deployment_limit") unless (1..100).includes?(@max_deployments)
      raise Failure.new(503, "invalid_grace_period") unless (0..30).includes?(@grace_days)
      @identity_runtime = identity || JoobQUI::Identity::Runtime.default(@db)
    end

    def self.manual_customer(org : UUID) : String
      "#{MANUAL_CUSTOMER_PREFIX}#{org}"
    end

    # The organization's Stripe customer; a hand-made row's placeholder is not one.
    def customer(org : UUID) : String?
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.customer_id).try { |id| id.starts_with?("cus_") ? id : nil }
    end

    # Records the Stripe customer of an organization. A placeholder left by a manual grant is replaced; a Stripe
    # customer already recorded is kept (the first one wins, so a retried Checkout does not make a second customer).
    def attach_customer(org : UUID, customer : String) : String
      @db.exec(
        "INSERT INTO billing_accounts(organization_id,customer_id) VALUES ($1,$2) " \
        "ON CONFLICT(organization_id) DO UPDATE SET customer_id=EXCLUDED.customer_id WHERE billing_accounts.customer_id NOT LIKE 'cus\\_%'",
        org, customer
      )
      self.customer(org).not_nil!
    end

    def subscription_id(org : UUID) : String?
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.subscription_id)
    end

    def stale?(org : UUID, sql : DB::Database | DB::Connection = @db) : Bool
      sql.query_one?("SELECT verified_at IS NULL OR verified_at<now()-interval '60 seconds' FROM billing_accounts WHERE organization_id=$1", org, as: Bool) != false
    end

    def manual_override?(org : UUID) : Bool
      @db.query_one?("SELECT manual_override FROM billing_accounts WHERE organization_id=$1", org, as: Bool) == true
    end

    def platform_admin?(account_id : Int64) : Bool
      @db.query_one?("SELECT platform_admin FROM accounts WHERE id=$1", account_id, as: Bool) == true
    end

    def eligible?(org : UUID) : Bool
      @db.query_one?(
        "SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false AND (manual_override=true OR verified_at>now()-interval '90 seconds')",
        org, as: Bool
      ) == true
    end

    def update(evidence : Subscription) : Nil
      @db.transaction { |tx| update(evidence, tx.connection) }
    end

    def update(evidence : Subscription, sql : DB::Connection) : Nil
      row = sql.query_one?("SELECT organization_id,subscription_id,state,paid_until,manual_override FROM billing_accounts WHERE customer_id=$1 FOR UPDATE", evidence.customer_id, as: {UUID, String?, String, Time?, Bool}) || return
      # Manual override protection: do not let Stripe overwrite manual grant
      return if row[4]

      return unless row[1].nil? || row[1] == evidence.subscription_id || evidence.eligible
      state = evidence.eligible ? "active" : "unverified"
      paid_until = evidence.paid_until
      # Grace: a renewal that failed keeps an active subscription active until the unpaid period started plus
      # grace_days. Counting from the period start (not from the stored paid_until) means repeated events never
      # extend it. A refund or dispute has no grace (`arrears_since` is nil then).
      if !evidence.eligible && row[2] == "active" && row[1] == evidence.subscription_id && (since = evidence.arrears_since) && @grace_days > 0
        grace_end = since + @grace_days.days
        if grace_end > Time.utc
          state = "active"
          paid_until = grace_end
        end
      end
      tier = evidence.tier
      tier_limits = Tier.limits_for(tier)

      sql.exec(
        "UPDATE billing_accounts SET subscription_id=$2,state=$3,paid_until=$4,tier=$5,max_users=$6,max_deployments=$7,sso_allowed=$8,verified_at=now() WHERE customer_id=$1",
        evidence.customer_id,
        evidence.subscription_id,
        state,
        paid_until,
        tier,
        tier_limits[:max_users],
        tier_limits[:max_deployments],
        tier_limits[:sso_allowed]
      )
      if row[1] != evidence.subscription_id || row[2] != state || row[3] != paid_until
        outcome = state == "active" && !evidence.eligible ? "grace" : state
        sql.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'stripe',$2,$3)", row[0], "billing.subscription:#{evidence.subscription_id}", outcome)
      end
    end

    def status(org : UUID) : String
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.state) || "unlicensed"
    end

    def financial_hold(customer : String) : Nil
      Records::BillingAccount.update(@db).set(financial_hold: true, verified_at: Records.database_time(@db)).where(customer_id: customer).commit
    end

    def event_seen?(id : String) : Bool
      !Records::BillingEvent.on(@db).where(event_id: id).first.nil?
    end

    def reconcile(org : UUID, &block : String -> Subscription) : Nil
      return unless stale?(org)
      @db.transaction do |tx|
        c = tx.connection
        c.exec("SET LOCAL statement_timeout='8s'")
        row = c.query_one?("SELECT customer_id,subscription_id,manual_override FROM billing_accounts WHERE organization_id=$1 FOR UPDATE", org, as: {String, String?, Bool})
        if row && !row[2] && stale?(org, c)
          if id = row[1]
            evidence = yield id
            raise Failure.new(503, "billing_customer_mismatch") unless evidence.customer_id == row[0]
            update(evidence, c)
          end
        end
      end
    end

    def process_event(id : String, customer : String?, subscription : String?, &block : String -> Subscription) : Nil
      failure = nil.as(Failure?)
      @db.transaction do |tx|
        c = tx.connection
        c.exec("SET LOCAL statement_timeout='8s'")
        c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1, 74821))", id)
        unless Records::BillingEvent.on(c).where(event_id: id).first
          if customer
            row = c.query_one?("SELECT organization_id,subscription_id,manual_override FROM billing_accounts WHERE customer_id=$1 FOR UPDATE", customer, as: {UUID, String?, Bool})
            if row && !row[2]
              target = subscription || row[1]
              if target
                begin
                  evidence = yield target
                  raise Failure.new(503, "billing_customer_mismatch") unless evidence.customer_id == customer
                  update(evidence, c)
                rescue ex : Failure
                  failure = ex
                  if subscription.nil? || row[1].nil? || row[1] == subscription
                    c.exec("UPDATE billing_accounts SET state='unverified',verified_at=NULL WHERE customer_id=$1 AND manual_override=false", customer)
                    c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'stripe','billing.verification','unavailable')", row[0])
                  end
                end
              end
            end
          end
          Records::BillingEvent.insert(c).values(event_id: id).on_conflict(:event_id).do_nothing.commit unless failure
        end
      end
      raise failure.not_nil! if failure
    end

    def register(actor : Actor, origin : String, name : String = "") : {Deployment, String, String}
      admin(actor)
      raise Failure.new(402, "paid_license_required") unless eligible?(actor.organization_id)
      normalized = Licensing.origin(origin)
      secret, id = Random::Secure.hex(32), UUID.random
      tier = "starter"
      max_users = 5
      allowed_deployments = @max_deployments
      sso_allowed = false
      paid_until = Time.utc + 30.days

      @db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74822))", actor.organization_id.to_s)

        billing_row = c.query_one?(
          "SELECT tier, max_users, max_deployments, sso_allowed, paid_until FROM billing_accounts WHERE organization_id=$1",
          actor.organization_id,
          as: {String, Int32, Int32, Bool, Time?}
        )

        if billing_row
          tier = billing_row[0]
          max_users = billing_row[1]
          allowed_deployments = billing_row[2] > 0 ? billing_row[2] : @max_deployments
          sso_allowed = billing_row[3]
          paid_until = billing_row[4] || (Time.utc + 30.days)
        end

        current_count = c.query_one(
          "SELECT count(*) FROM licensed_deployments WHERE organization_id=$1 AND disabled_at IS NULL",
          actor.organization_id,
          as: Int64
        )
        raise Failure.new(409, "deployment_limit_reached") if current_count >= allowed_deployments

        previous = c.query_one?(
          "SELECT id FROM licensed_deployments WHERE organization_id=$1 AND origin=$2 AND disabled_at IS NOT NULL",
          actor.organization_id,
          normalized,
          as: UUID
        )

        if previous
          id = previous
          Records::LicensedOauthCode.delete(c).where(deployment_id: id.to_s).commit
          Records::LicensedAccessToken.update(c).set(revoked_at: Records.database_time(c)).where(deployment_id: id.to_s, revoked_at: nil).commit
          c.exec(
            "UPDATE licensed_deployments SET secret_hash=$2, disabled_at=NULL, auth_protocol='authly', name=$3, created_at=now() WHERE id=$1",
            id, sha(secret), name
          )
        else
          c.exec(
            "INSERT INTO licensed_deployments(id, organization_id, origin, secret_hash, auth_protocol, name) VALUES($1, $2, $3, $4, 'authly', $5)",
            id, actor.organization_id, normalized, sha(secret), name
          )
        end
        audit(c, actor, "license.deployment.register", id.to_s)
      end

      claims = EntitlementClaims.new(
        iss: @identity_runtime.settings.issuer,
        org: actor.organization_id.to_s,
        cid: id.to_s,
        origin: normalized,
        tier: tier,
        max_users: max_users,
        max_deployments: allowed_deployments,
        sso_allowed: sso_allowed,
        iat: Time.utc.to_unix,
        exp: paid_until.to_unix,
      )
      smart_token = SmartToken.mint(claims, secret, @identity_runtime.settings.signing_key, @identity_runtime.settings.key_id)

      {Deployment.new(id, actor.organization_id, normalized, false, name), secret, smart_token}
    rescue CQL::Postgres::UniqueViolation
      raise Failure.new(409, "deployment_already_registered")
    end

    def rotate_secret(actor : Actor, id : UUID) : {Deployment, String, String}
      admin(actor)
      raise Failure.new(402, "paid_license_required") unless eligible?(actor.organization_id)

      new_secret = Random::Secure.hex(32)
      origin = ""
      name = ""
      tier = "starter"
      max_users = 5
      max_deployments = @max_deployments
      sso_allowed = false
      paid_until = Time.utc + 30.days

      @db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74822))", actor.organization_id.to_s)

        dep_row = c.query_one?(
          "SELECT origin, disabled_at, name FROM licensed_deployments WHERE id=$1 AND organization_id=$2 FOR UPDATE",
          id, actor.organization_id,
          as: {String, Time?, String}
        ) || raise Failure.new(404, "deployment_not_found")

        raise Failure.new(403, "deployment_disabled") unless dep_row[1].nil?
        origin = dep_row[0]
        name = dep_row[2]

        billing_row = c.query_one?(
          "SELECT tier, max_users, max_deployments, sso_allowed, paid_until FROM billing_accounts WHERE organization_id=$1",
          actor.organization_id,
          as: {String, Int32, Int32, Bool, Time?}
        ) || raise Failure.new(402, "paid_license_required")

        tier = billing_row[0]
        max_users = billing_row[1]
        max_deployments = billing_row[2] > 0 ? billing_row[2] : @max_deployments
        sso_allowed = billing_row[3]
        paid_until = billing_row[4] || (Time.utc + 30.days)

        Records::LicensedOauthCode.delete(c).where(deployment_id: id.to_s).commit
        Records::LicensedAccessToken.update(c).set(revoked_at: Records.database_time(c)).where(deployment_id: id.to_s, revoked_at: nil).commit

        c.exec("UPDATE licensed_deployments SET secret_hash=$2, created_at=now() WHERE id=$1", id, sha(new_secret))
        audit(c, actor, "license.deployment.rotate_secret", id.to_s)
      end

      claims = EntitlementClaims.new(
        iss: @identity_runtime.settings.issuer,
        org: actor.organization_id.to_s,
        cid: id.to_s,
        origin: origin,
        tier: tier,
        max_users: max_users,
        max_deployments: max_deployments,
        sso_allowed: sso_allowed,
        iat: Time.utc.to_unix,
        exp: paid_until.to_unix,
      )
      smart_token = SmartToken.mint(claims, new_secret, @identity_runtime.settings.signing_key, @identity_runtime.settings.key_id)

      {Deployment.new(id, actor.organization_id, origin, false, name), new_secret, smart_token}
    end

    def heartbeat(
      deployment_id : UUID,
      secret : String,
      origin : String,
      active_users : Int32,
      version : String,
    ) : Entitlement
      dep_row = @db.query_one?(
        "SELECT organization_id, origin, secret_hash, disabled_at, name FROM licensed_deployments WHERE id=$1",
        deployment_id,
        as: {UUID, String, String, Time?, String}
      )
      raise Failure.new(401, "unauthorized") if dep_row.nil?

      # Constant-time comparison against SHA-256 hash
      raise Failure.new(401, "unauthorized") unless Crypto::Subtle.constant_time_compare(sha(secret), dep_row[2])
      raise Failure.new(403, "deployment_disabled") unless dep_row[3].nil?

      org_id = dep_row[0]
      dep_origin = dep_row[1]
      now = Time.utc

      # Update deployment telemetry
      @db.exec(
        "UPDATE licensed_deployments SET last_heartbeat_at=$2, reported_users=$3, reported_version=$4 WHERE id=$1",
        deployment_id, now, active_users, version
      )

      # Check billing account state & subscription
      billing_row = @db.query_one?(
        "SELECT state, paid_until, financial_hold, tier, max_users, max_deployments, sso_allowed FROM billing_accounts WHERE organization_id=$1",
        org_id,
        as: {String, Time?, Bool, String, Int32, Int32, Bool}
      )
      raise Failure.new(402, "subscription_unpaid") if billing_row.nil?

      state = billing_row[0]
      paid_until = billing_row[1]
      financial_hold = billing_row[2]
      tier = billing_row[3]
      max_users = billing_row[4]
      max_deployments = billing_row[5] > 0 ? billing_row[5] : @max_deployments
      sso_allowed = billing_row[6]

      if financial_hold || paid_until.nil? || paid_until <= now || state != "active"
        raise Failure.new(402, "subscription_unpaid")
      end

      effective_paid_until = paid_until.not_nil!

      claims = EntitlementClaims.new(
        iss: @identity_runtime.settings.issuer,
        org: org_id.to_s,
        cid: deployment_id.to_s,
        origin: dep_origin,
        tier: tier,
        max_users: max_users,
        max_deployments: max_deployments,
        sso_allowed: sso_allowed,
        iat: now.to_unix,
        exp: effective_paid_until.to_unix,
      )
      smart_token = SmartToken.mint(claims, secret, @identity_runtime.settings.signing_key, @identity_runtime.settings.key_id)

      Entitlement.new(
        eligible: true,
        status: "active",
        tier: tier,
        max_users: max_users,
        max_deployments: max_deployments,
        sso_allowed: sso_allowed,
        paid_until: effective_paid_until,
        organization_id: org_id,
        deployment_id: deployment_id,
        license_key: smart_token,
      )
    end

    def deployments(org : UUID) : Array(Deployment)
      Records::LicensedDeployment.on(@db).where(organization_id: org.to_s).order(created_at: :desc).limit(25).all.map do |record|
        Deployment.new(
          id: record.id!,
          organization_id: record.organization_id,
          origin: record.origin,
          disabled: !record.disabled_at.nil?,
          name: record.name,
          last_heartbeat_at: record.last_heartbeat_at,
          reported_users: record.reported_users,
          reported_version: record.reported_version,
        )
      end
    end

    def disable(actor : Actor, id : UUID) : Nil
      admin(actor)
      @db.transaction do |tx|
        Records::LicensedDeployment.update(tx.connection).set(disabled_at: Records.database_time(tx.connection)).where(organization_id: actor.organization_id.to_s, id: id.to_s).commit
        tx.connection.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", id.to_s)
        audit(tx.connection, actor, "license.deployment.disable", id.to_s)
      end
    end

    def deployment(actor : Actor, id : UUID) : Deployment
      raise Failure.new(403, "organization_credential_required") if actor.restricted
      record = Records::LicensedDeployment.on(@db).where(organization_id: actor.organization_id.to_s, id: id.to_s, disabled_at: nil).first || raise Failure.new(404, "deployment_not_found")
      Deployment.new(record.id!, record.organization_id, record.origin, false, record.name, record.last_heartbeat_at, record.reported_users, record.reported_version)
    end

    def authorize_oidc(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String, scope : String, nonce : String) : String
      target = deployment(actor, id)
      raise Failure.new(402, "paid_license_required") unless eligible?(target.organization_id)
      raise Failure.new(422, "invalid_authorization_request") unless /\A[A-Za-z0-9_-]{43}\z/.matches?(challenge) && /\A[A-Za-z0-9_-]{32,128}\z/.matches?(state) && redirect == target.callback
      raise Failure.new(401, "browser_session_required") unless @identity_runtime.deployment_session_valid?(sha(browser), actor.account_id, actor.organization_id)
      if scope.split.includes?("openid")
        raise Failure.new(400, "invalid_request") unless @identity_runtime.clients.allowed_scopes?(id.to_s, scope) && /\A[A-Za-z0-9_-]{16,128}\z/.matches?(nonce)
      else
        raise Failure.new(400, "invalid_scope") unless scope == "selfhost:operate"
      end
      @identity_runtime.begin_issuance!
      code = Authly::Code.new(id.to_s, scope, redirect, challenge, "S256", "account:#{actor.account_id}", nonce).jwt
      @db.transaction do |tx|
        Records::LicensedOauthCode.insert(tx).values(code_hash: sha(code), organization_id: actor.organization_id.to_s, deployment_id: id.to_s, account_id: actor.account_id, browser_hash: sha(browser), challenge: challenge, expires_at: Records.database_time(tx.connection) + 60.seconds).commit
        audit(tx.connection, actor, "license.login.authorize", id.to_s)
      end
      target.callback + "?" + URI::Params{"code" => code, "state" => state}.to_s
    end

    def platform_organizations : Array(Records::PlatformOrganization)
      sql = <<-SQL
        SELECT o.id, o.name, o.slug,
               COALESCE(b.tier, 'starter'),
               COALESCE(b.state, 'unlicensed'),
               COALESCE(b.max_users, 5),
               COALESCE(b.max_deployments, 1),
               COALESCE(b.sso_allowed, false),
               COALESCE(b.manual_override, false),
               b.paid_until,
               COALESCE(d.count, 0)::int4,
               o.created_at
        FROM organizations o
        LEFT JOIN billing_accounts b ON b.organization_id = o.id
        LEFT JOIN (
          SELECT organization_id, count(*) as count
          FROM licensed_deployments
          WHERE disabled_at IS NULL
          GROUP BY organization_id
        ) d ON d.organization_id = o.id
        ORDER BY o.created_at DESC
        LIMIT 200
      SQL
      @db.query_all(sql) do |rs|
        Records::PlatformOrganization.new(
          id: rs.read(UUID),
          name: rs.read(String),
          slug: rs.read(String),
          tier: rs.read(String),
          state: rs.read(String),
          max_users: rs.read(Int32),
          max_deployments: rs.read(Int32),
          sso_allowed: rs.read(Bool),
          manual_override: rs.read(Bool),
          paid_until: rs.read(Time?),
          deployments_count: rs.read(Int32),
          created_at: rs.read(Time),
        )
      end
    end

    def platform_override_license(
      org_id : UUID,
      tier : String,
      state : String,
      max_users : Int32,
      max_deployments : Int32,
      sso_allowed : Bool,
      paid_until : Time?,
    ) : Nil
      Tier.parse(tier)
      raise Failure.new(422, "invalid_license_state") unless %w[active unverified].includes?(state)
      @db.transaction do |tx|
        c = tx.connection
        # An organization that never had a billing row (signed up, never paid) gets one: an upsert, not an update.
        c.exec(
          "INSERT INTO billing_accounts(organization_id, customer_id, tier, state, max_users, max_deployments, sso_allowed, paid_until, manual_override, verified_at) " \
          "VALUES ($7, $8, $1, $2, $3, $4, $5, $6, true, now()) " \
          "ON CONFLICT(organization_id) DO UPDATE SET tier=EXCLUDED.tier, state=EXCLUDED.state, max_users=EXCLUDED.max_users, max_deployments=EXCLUDED.max_deployments, " \
          "sso_allowed=EXCLUDED.sso_allowed, paid_until=EXCLUDED.paid_until, manual_override=true, verified_at=now()",
          tier, state, max_users, max_deployments, sso_allowed, paid_until, org_id, Ledger.manual_customer(org_id)
        )
        c.exec(
          "INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, 'platform-admin', 'platform.license.override', 'success')",
          org_id
        )
      end
    end

    # Ends a manual grant: Stripe evidence decides again. Without a subscription the organization has no licence.
    def platform_clear_override(org_id : UUID, actor : String = "platform-admin") : Bool
      changed = false
      @db.transaction do |tx|
        c = tx.connection
        changed = c.exec(
          "UPDATE billing_accounts SET manual_override=false, state='unverified', verified_at=NULL, " \
          "paid_until=CASE WHEN subscription_id IS NULL THEN NULL ELSE paid_until END WHERE organization_id=$1 AND manual_override=true",
          org_id
        ).rows_affected == 1
        c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'platform.license.clear_override', $3)", org_id, actor, changed ? "success" : "unchanged")
      end
      changed
    end

    # Attaches an existing Stripe customer (for example one invoiced by hand) to an organization, replacing a
    # placeholder; refuses when another organization already holds it or a different Stripe customer is recorded.
    def platform_attach_customer(org_id : UUID, customer : String, actor : String = "platform-admin") : Nil
      raise Failure.new(422, "invalid_billing_reference") unless /\Acus_[A-Za-z0-9]{1,200}\z/.matches?(customer)
      @db.transaction do |tx|
        c = tx.connection
        raise Failure.new(404, "organization_not_found") unless c.query_one?("SELECT id FROM organizations WHERE id=$1", org_id, as: UUID)
        holder = c.query_one?("SELECT organization_id FROM billing_accounts WHERE customer_id=$1", customer, as: UUID)
        raise Failure.new(409, "customer_already_attached") if holder && holder != org_id
        current = c.query_one?("SELECT customer_id FROM billing_accounts WHERE organization_id=$1 FOR UPDATE", org_id, as: String)
        raise Failure.new(409, "customer_already_attached") if current && current.starts_with?("cus_") && current != customer
        c.exec(
          "INSERT INTO billing_accounts(organization_id,customer_id) VALUES ($1,$2) ON CONFLICT(organization_id) DO UPDATE SET customer_id=EXCLUDED.customer_id, verified_at=NULL",
          org_id, customer
        )
        c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'billing.customer.attach', 'success')", org_id, actor)
      end
    end

    # Organizations with a Stripe subscription whose evidence was last read more than `age` ago (oldest first).
    def stale_subscriptions(age : Time::Span = 6.hours, limit : Int32 = 20) : Array(UUID)
      @db.query_all(
        "SELECT organization_id FROM billing_accounts WHERE subscription_id IS NOT NULL AND manual_override=false " \
        "AND (verified_at IS NULL OR verified_at < now() - make_interval(secs => $1)) ORDER BY verified_at NULLS FIRST LIMIT $2",
        age.total_seconds, limit, as: UUID
      )
    end

    def platform_override_license(org_id : UUID, req : JoobQUI::ControlPlane::PlatformLicenseOverrideRequest) : Nil
      platform_override_license(
        org_id: org_id,
        tier: req.tier,
        state: req.state,
        max_users: req.max_users,
        max_deployments: req.max_deployments,
        sso_allowed: req.sso_allowed,
        paid_until: req.paid_until
      )
    end

    def platform_deployments : Array(Records::PlatformDeployment)
      sql = <<-SQL
        SELECT ld.id, ld.organization_id, o.name,
               COALESCE(ld.name, ''), ld.origin,
               ld.reported_version, COALESCE(ld.reported_users, 0),
               ld.last_heartbeat_at, (ld.disabled_at IS NOT NULL),
               ld.created_at
        FROM licensed_deployments ld
        JOIN organizations o ON o.id = ld.organization_id
        ORDER BY ld.created_at DESC
        LIMIT 200
      SQL
      @db.query_all(sql) do |rs|
        Records::PlatformDeployment.new(
          id: rs.read(UUID),
          organization_id: rs.read(UUID),
          organization_name: rs.read(String),
          name: rs.read(String),
          origin: rs.read(String),
          reported_version: rs.read(String?),
          reported_users: rs.read(Int32),
          last_heartbeat_at: rs.read(Time?),
          disabled: rs.read(Bool),
          created_at: rs.read(Time),
        )
      end
    end

    def platform_set_deployment_disabled(id : UUID, disabled : Bool) : Nil
      @db.transaction do |tx|
        c = tx.connection
        if disabled
          c.exec("UPDATE licensed_deployments SET disabled_at=now() WHERE id=$1", id)
          c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", id.to_s)
        else
          c.exec("UPDATE licensed_deployments SET disabled_at=NULL WHERE id=$1", id)
        end
        c.exec(
          "INSERT INTO control_audit(organization_id, actor, action, outcome) SELECT organization_id, 'platform-admin', $1, 'success' FROM licensed_deployments WHERE id=$2",
          disabled ? "platform.deployment.disable" : "platform.deployment.enable", id
        )
      end
    end

    def admin(actor : Actor) : Nil
      raise Failure.new(403, "admin_required") unless actor.role == "admin" && !actor.restricted
    end

    private def audit(c, actor, action, resource)
      Records::ControlAudit.insert(c).values(organization_id: actor.organization_id.to_s, actor: "account:#{actor.account_id}", action: "#{action}:#{resource}", outcome: "success").commit
    end

    private def sha(value)
      Digest::SHA256.hexdigest(value)
    end
  end
end
