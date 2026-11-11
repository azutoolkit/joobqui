require "./pro_issuer"
require "./enrollment_seal"

module JoobQUI::Licensing
  # One bounded control-plane pool. All ownership predicates are explicit;
  # the customer Redis connection never participates in identity or billing.
  class Ledger < LicenseStore
    alias Records = JoobQUI::ControlPlane::Records

    Log = ::Log.for("joobqui.licensing.ledger")

    getter db : DB::Database
    getter identity_runtime : JoobQUI::Identity::Runtime

    # A billing row made by hand (bootstrap, platform:grant-license, a platform override) has no Stripe customer yet.
    MANUAL_CUSTOMER_PREFIX = "manual:"

    getter grace_days : Int32
    # The portal's Pro token minter, or nil when no Ed25519 signing key is configured (then deployments run Core
    # only). An invalid key never produces a token — it is logged and treated as absent, so an otherwise-working
    # control plane still boots, but it never mints an unsigned or forged Pro token.
    getter pro_issuer : ProIssuer?
    getter pro_ttl_default : Int32

    def initialize(@db : DB::Database, @max_deployments : Int32 = 1, identity : JoobQUI::Identity::Runtime? = nil, @grace_days : Int32 = 7, pro_issuer : ProIssuer? = nil, env = ENV)
      raise Failure.new(503, "invalid_deployment_limit") unless (1..100).includes?(@max_deployments)
      raise Failure.new(503, "invalid_grace_period") unless (0..30).includes?(@grace_days)
      @identity_runtime = identity || JoobQUI::Identity::Runtime.default(@db)
      @pro_ttl_default = ProIssuer.default_ttl_days(env)
      @pro_issuer = pro_issuer || build_pro_issuer(env)
    end

    private def build_pro_issuer(env) : ProIssuer?
      ProIssuer.from_env(env)
    rescue ex : ProToken::Error
      # Fail closed for minting without failing the boot: a misconfigured signing key disables Pro issuance
      # entirely (no token), rather than producing an unsigned or forged one.
      Log.error { "Pro signing key unusable (#{ex.message}); Pro tokens will not be issued" }
      nil
    end

    def self.manual_customer(org : UUID) : String
      "#{MANUAL_CUSTOMER_PREFIX}#{org}"
    end

    # The billing row of an organization that has not subscribed: Community, a licence with no payment behind it.
    COMMUNITY_CUSTOMER_PREFIX = "community:"
    # How long a Community licence runs from its last check-in (each heartbeat renews it).
    COMMUNITY_PERIOD = 30.days

    def self.community_customer(org : UUID) : String
      "#{COMMUNITY_CUSTOMER_PREFIX}#{org}"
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

    # Whether the organization may connect servers and have them licensed: a subscription Stripe confirmed lately, a
    # manual grant, or Community (no payment to confirm).
    def eligible?(org : UUID) : Bool
      @db.query_one?(
        "SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false AND (manual_override=true OR tier='community' OR verified_at>now()-interval '90 seconds')",
        org, as: Bool
      ) == true
    end

    # Whether a paid subscription is in force (Community is not one): what Checkout asks before selling another.
    def subscribed?(org : UUID) : Bool
      @db.query_one?(
        "SELECT true FROM billing_accounts WHERE organization_id=$1 AND tier<>'community' AND state='active' AND paid_until>now() AND financial_hold=false",
        org, as: Bool
      ) == true
    end

    # Every organization has a licence: the Community one until it subscribes, so a server can connect and keep
    # running without a payment. A row left by a Checkout that was never paid is Community too.
    def ensure_community(org : UUID) : Nil
      community = Tier::Community
      @db.exec(
        "INSERT INTO billing_accounts(organization_id,customer_id,state,tier,max_users,max_deployments,sso_allowed,paid_until,verified_at) " \
        "VALUES ($1,$2,'active',$3,$4,$5,$6,now()+interval '30 days',now()) ON CONFLICT(organization_id) DO NOTHING",
        org, Ledger.community_customer(org), community.wire, community.max_users, community.max_deployments, community.sso_allowed?
      )
      @db.exec(
        "UPDATE billing_accounts SET state='active',tier=$2,max_users=$3,max_deployments=$4,sso_allowed=$5,paid_until=now()+interval '30 days',verified_at=now() " \
        "WHERE organization_id=$1 AND subscription_id IS NULL AND manual_override=false AND financial_hold=false AND state<>'active'",
        org, community.wire, community.max_users, community.max_deployments, community.sso_allowed?
      )
    end

    def update(evidence : Subscription) : Nil
      @db.transaction { |tx| update(evidence, tx.connection) }
    end

    def update(evidence : Subscription, sql : DB::Connection) : Nil
      row = sql.query_one?("SELECT organization_id,subscription_id,state,paid_until,manual_override,tier FROM billing_accounts WHERE customer_id=$1 FOR UPDATE", evidence.customer_id, as: {UUID, String?, String, Time?, Bool, String}) || return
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
      recorded_state = state
      downgraded = state != "active"
      if downgraded && row[5] == Tier::Community.wire && row[2] == "active" && row[1] == evidence.subscription_id
        # Already at Community: nothing changes, and nothing is audited again at every read of the evidence.
        sql.exec("UPDATE billing_accounts SET verified_at=now() WHERE customer_id=$1", evidence.customer_id)
        return
      end
      if downgraded
        # A subscription that ended, or is past its grace, leaves the organization at Community, not locked out:
        # its servers keep running with the free plan's limits until it subscribes again.
        tier = Tier::Community.wire
        state = "active"
        paid_until = Time.utc + COMMUNITY_PERIOD
      end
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
        outcome = if downgraded
                    "downgraded"
                  elsif recorded_state == "active" && !evidence.eligible
                    "grace"
                  else
                    state
                  end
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
      ensure_community(actor.organization_id)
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
          "SELECT id, platform_disabled_at IS NOT NULL FROM licensed_deployments WHERE organization_id=$1 AND origin=$2 AND disabled_at IS NOT NULL",
          actor.organization_id,
          normalized,
          as: {UUID, Bool}
        )
        # Only the platform enables a deployment it disabled: connecting the address again does not.
        raise Failure.new(403, "deployment_disabled") if previous && previous[1]

        if previous
          id = previous[0]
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
      rotation(actor, id, apply: true)
    end

    # New credentials for deployment *id*: the secret and the licence key minted with it. With *apply* the deployment
    # switches to them now (the old secret stops working); without, nothing changes yet (a reconnect applies them when
    # its code is redeemed, `redeem_enrollment`).
    private def rotation(actor : Actor, id : UUID, apply : Bool) : {Deployment, String, String}
      admin(actor)
      ensure_community(actor.organization_id)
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

        if apply
          switch_secret(c, id, sha(new_secret))
          audit(c, actor, "license.deployment.rotate_secret", id.to_s)
        end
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

    # "Sign in with JoobQ" from a self-hosted server that has no licence yet: registers the deployment for *origin* (or,
    # when this organization already has an active one there, prepares new credentials for it: the server is being
    # reconnected, and the old credentials stop working once the code is redeemed) and returns a one-time code the
    # server redeems for its licence key with the PKCE verifier of *challenge* (`redeem_enrollment`). The key itself
    # never travels in the browser.
    def enroll(actor : Actor, origin : String, name : String, challenge : String) : String
      raise Failure.new(422, "invalid_enrollment_request") unless /\A[A-Za-z0-9_-]{43}\z/.matches?(challenge)
      normalized = Licensing.origin(origin)
      admin(actor)
      existing = @db.query_one?(
        "SELECT id FROM licensed_deployments WHERE organization_id=$1 AND origin=$2 AND disabled_at IS NULL",
        actor.organization_id, normalized, as: UUID
      )
      # A reconnect keeps the running server's credentials until the code is redeemed: a connect that is never
      # finished (a crafted link, an abandoned tab, a code sent to a server that is not waiting for it) changes nothing.
      deployment, secret, license_key = existing ? rotation(actor, existing, apply: false) : register(actor, normalized, name)
      pending_secret = existing ? sha(secret) : nil
      code = Random::Secure.urlsafe_base64(32, padding: false)
      @db.transaction do |tx|
        c = tx.connection
        c.exec("DELETE FROM licensed_enrollment_codes WHERE expires_at < now()")
        c.exec(
          "INSERT INTO licensed_enrollment_codes(code_hash, organization_id, deployment_id, challenge, sealed_license, expires_at, secret_hash, account_id) VALUES ($1, $2, $3, $4, $5, now() + interval '60 seconds', $6, $7)",
          sha(code), actor.organization_id, deployment.id, challenge, EnrollmentSeal.seal(license_key, code), pending_secret, actor.account_id
        )
        audit(c, actor, existing ? "license.deployment.reconnect" : "license.deployment.enroll", deployment.id.to_s)
      end
      code
    end

    # What the connect page shows before the admin confirms: the normalized address and whether this organization
    # already has an active deployment there (connecting then replaces its credentials).
    def enrollment_preview(actor : Actor, origin : String) : {String, Bool}
      raise Failure.new(403, "organization_credential_required") if actor.restricted
      normalized = Licensing.origin(origin)
      reconnect = @db.query_one(
        "SELECT count(*) FROM licensed_deployments WHERE organization_id=$1 AND origin=$2 AND disabled_at IS NULL",
        actor.organization_id, normalized, as: Int64
      ) > 0
      {normalized, reconnect}
    end

    # A deployment turning itself off ("Disconnect" in its console), authenticated by its own credentials.
    def self_disable(deployment_id : UUID, secret : String) : Nil
      row = @db.query_one?("SELECT organization_id, secret_hash FROM licensed_deployments WHERE id=$1 AND disabled_at IS NULL", deployment_id, as: {UUID, String})
      raise Failure.new(401, "unauthorized") unless row && Crypto::Subtle.constant_time_compare(sha(secret), row[1])
      @db.transaction do |tx|
        c = tx.connection
        c.exec("UPDATE licensed_deployments SET disabled_at=now() WHERE id=$1", deployment_id)
        c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", deployment_id.to_s)
        c.exec("DELETE FROM licensed_enrollment_codes WHERE deployment_id=$1", deployment_id)
        Records::ControlAudit.insert(c).values(organization_id: row[0].to_s, actor: "deployment:#{deployment_id}", action: "license.deployment.self_disable:#{deployment_id}", outcome: "success").commit
      end
    end

    # The licence key for a code from `enroll`, once, within 60 seconds, for the holder of the PKCE verifier.
    def redeem_enrollment(code : String, verifier : String) : String
      invalid = Failure.new(400, "invalid_enrollment_code")
      raise invalid unless /\A[A-Za-z0-9_-]{43}\z/.matches?(code) && /\A[A-Za-z0-9_-]{43,128}\z/.matches?(verifier)
      # Deleted first, on its own: a wrong verifier spends the code too.
      row = @db.query_one?(
        "DELETE FROM licensed_enrollment_codes WHERE code_hash=$1 RETURNING challenge, sealed_license, expires_at > now(), organization_id, deployment_id, secret_hash, account_id",
        sha(code), as: {String, String, Bool, UUID, UUID, String?, Int64?}
      ) || raise invalid
      challenge, sealed, fresh, org, deployment, pending_secret, account = row
      expected = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      raise invalid unless fresh && Crypto::Subtle.constant_time_compare(expected, challenge)
      license_key = EnrollmentSeal.open(sealed, code) || raise invalid
      if pending_secret
        # The reconnect happens now: the new server holds the key, so the old credentials stop working.
        @db.transaction do |tx|
          c = tx.connection
          c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74822))", org.to_s)
          active = c.query_one?("SELECT true FROM licensed_deployments WHERE id=$1 AND organization_id=$2 AND disabled_at IS NULL FOR UPDATE", deployment, org, as: Bool)
          raise invalid unless active
          switch_secret(c, deployment, pending_secret)
          Records::ControlAudit.insert(c).values(organization_id: org.to_s, actor: account ? "account:#{account}" : "deployment:#{deployment}", action: "license.deployment.rotate_secret:#{deployment}", outcome: "success").commit
        end
      end
      license_key
    end

    # Makes *secret_hash* the deployment's credential; sign-ins made under the old one end.
    private def switch_secret(c : DB::Connection, id : UUID, secret_hash : String) : Nil
      Records::LicensedOauthCode.delete(c).where(deployment_id: id.to_s).commit
      Records::LicensedAccessToken.update(c).set(revoked_at: Records.database_time(c)).where(deployment_id: id.to_s, revoked_at: nil).commit
      c.exec("UPDATE licensed_deployments SET secret_hash=$2, created_at=now() WHERE id=$1", id, secret_hash)
    end

    def heartbeat(
      deployment_id : UUID,
      secret : String,
      origin : String,
      active_users : Int32,
      version : String,
      instance_id : String? = nil,
      worker_count : Int32 = 0,
      pro_features : String = "",
      source_ip : String? = nil,
    ) : Entitlement
      dep_row = @db.query_one?(
        "SELECT organization_id, origin, secret_hash, disabled_at, name, pro_revoked_at FROM licensed_deployments WHERE id=$1",
        deployment_id,
        as: {UUID, String, String, Time?, String, Time?}
      )
      raise Failure.new(401, "unauthorized") if dep_row.nil?

      # Constant-time comparison against SHA-256 hash
      raise Failure.new(401, "unauthorized") unless Crypto::Subtle.constant_time_compare(sha(secret), dep_row[2])
      raise Failure.new(403, "deployment_disabled") unless dep_row[3].nil?

      org_id = dep_row[0]
      dep_origin = dep_row[1]
      pro_revoked = !dep_row[5].nil?
      now = Time.utc

      # Update deployment telemetry
      @db.exec(
        "UPDATE licensed_deployments SET last_heartbeat_at=$2, reported_users=$3, reported_version=$4 WHERE id=$1",
        deployment_id, now, active_users, version
      )

      # Check billing account state & subscription
      billing_row = heartbeat_billing_row(org_id) || begin
        ensure_community(org_id)
        heartbeat_billing_row(org_id)
      end
      raise Failure.new(402, "subscription_unpaid") if billing_row.nil?

      state = billing_row[0]
      paid_until = billing_row[1]
      financial_hold = billing_row[2]
      tier = billing_row[3]
      max_users = billing_row[4]
      max_deployments = billing_row[5] > 0 ? billing_row[5] : @max_deployments
      sso_allowed = billing_row[6]
      pro_ttl_days = billing_row[7] || @pro_ttl_default

      # Only a hold (a dispute or refund) locks a deployment out.
      raise Failure.new(402, "subscription_unpaid") if financial_hold

      community = tier == Tier::Community.wire
      if community || paid_until.nil? || paid_until <= now || state != "active"
        # No subscription is in force: the deployment goes on with the Community licence, renewed from this check-in,
        # rather than being locked out. It gets no paid Pro key.
        plan = Tier::Community
        tier, max_users, max_deployments, sso_allowed = plan.wire, plan.max_users, plan.max_deployments, plan.sso_allowed?
        paid_until = now + COMMUNITY_PERIOD
        community = true
        @db.exec("UPDATE billing_accounts SET paid_until=$2,verified_at=now() WHERE organization_id=$1 AND tier='community'", org_id, paid_until)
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

      # Mint the Pro token for an eligible, non-revoked deployment. `servers` is the licensed deployment count;
      # `exp` follows the org's TTL, capped at paid_until + grace. A revoked deployment, or a portal with no
      # signing key, gets no Pro token (Core keeps working).
      pro_token = nil.as(String?)
      if !pro_revoked && !community && (issuer = @pro_issuer)
        pro_token = issuer.mint_paid(
          subject: org_id.to_s,
          deployment: deployment_id.to_s,
          tier: tier,
          servers: max_deployments,
          paid_until: effective_paid_until,
          ttl_days: pro_ttl_days,
          grace_days: @grace_days,
          now: now,
        )
      end

      record_pro_usage(org_id, deployment_id, instance_id, worker_count, pro_features, source_ip, pro_active: !pro_token.nil?)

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
        pro_license_key: pro_token,
        features: claims.feature_list,
      )
    end

    private def heartbeat_billing_row(org_id : UUID) : {String, Time?, Bool, String, Int32, Int32, Bool, Int32?}?
      @db.query_one?(
        "SELECT state, paid_until, financial_hold, tier, max_users, max_deployments, sso_allowed, pro_key_ttl_days FROM billing_accounts WHERE organization_id=$1",
        org_id,
        as: {String, Time?, Bool, String, Int32, Int32, Bool, Int32?}
      )
    end

    # Records one Pro usage report (best effort; telemetry must never fail a heartbeat). Only recorded when the
    # client sent an instance id.
    private def record_pro_usage(org_id : UUID, deployment_id : UUID, instance_id : String?, worker_count : Int32, features : String, source_ip : String?, pro_active : Bool) : Nil
      id = instance_id.try(&.strip.presence) || return
      return unless /\A[A-Za-z0-9._:-]{1,128}\z/.matches?(id)
      ip = source_ip.try(&.strip.presence).try { |v| v.bytesize <= 64 ? v : nil }
      @db.exec(
        "INSERT INTO pro_usage_reports(organization_id, deployment_id, instance_id, worker_count, features, source_ip, pro_active) VALUES ($1,$2,$3,$4,$5,$6,$7)",
        org_id, deployment_id, id, worker_count.clamp(0, Int32::MAX), features.byte_slice(0, Math.min(features.bytesize, 2048)), ip, pro_active
      )
    rescue
      # Non-fatal: a telemetry write must not break a licence renewal.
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
        c = tx.connection
        # Only this organization's deployment: the sign-ins revoked below are found by deployment id alone.
        changed = c.exec("UPDATE licensed_deployments SET disabled_at=COALESCE(disabled_at, now()) WHERE id=$1 AND organization_id=$2", id, actor.organization_id).rows_affected
        raise Failure.new(404, "deployment_not_found") if changed.zero?
        c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", id.to_s)
        c.exec("DELETE FROM licensed_enrollment_codes WHERE deployment_id=$1", id)
        audit(c, actor, "license.deployment.disable", id.to_s)
      end
    end

    def deployment(actor : Actor, id : UUID) : Deployment
      raise Failure.new(403, "organization_credential_required") if actor.restricted
      record = Records::LicensedDeployment.on(@db).where(organization_id: actor.organization_id.to_s, id: id.to_s, disabled_at: nil).first || raise Failure.new(404, "deployment_not_found")
      Deployment.new(record.id!, record.organization_id, record.origin, false, record.name, record.last_heartbeat_at, record.reported_users, record.reported_version)
    end

    def authorize_oidc(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String, scope : String, nonce : String) : String
      target = deployment(actor, id)
      ensure_community(target.organization_id)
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
               o.created_at,
               b.pro_key_ttl_days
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
          pro_key_ttl_days: rs.read(Int32?),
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
               ld.created_at, (ld.pro_revoked_at IS NOT NULL)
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
          pro_revoked: rs.read(Bool),
        )
      end
    end

    def platform_set_deployment_disabled(id : UUID, disabled : Bool) : Nil
      @db.transaction do |tx|
        c = tx.connection
        if disabled
          c.exec("UPDATE licensed_deployments SET disabled_at=COALESCE(disabled_at, now()), platform_disabled_at=now() WHERE id=$1", id)
          c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", id.to_s)
          c.exec("DELETE FROM licensed_enrollment_codes WHERE deployment_id=$1", id)
        else
          c.exec("UPDATE licensed_deployments SET disabled_at=NULL, platform_disabled_at=NULL WHERE id=$1", id)
        end
        c.exec(
          "INSERT INTO control_audit(organization_id, actor, action, outcome) SELECT organization_id, 'platform-admin', $1, 'success' FROM licensed_deployments WHERE id=$2",
          disabled ? "platform.deployment.disable" : "platform.deployment.enable", id
        )
      end
    end

    # Sets (or clears, with nil) an organization's per-customer Pro key lifetime. Platform-admin only; audited. Only
    # newly issued keys use the new value — keys already in a deployment's hands keep their `exp`.
    def platform_set_pro_key_ttl(org_id : UUID, days : Int32?, actor : String = "platform-admin") : Nil
      raise Failure.new(422, "invalid_pro_key_ttl") if days && !(1..3650).includes?(days)
      @db.transaction do |tx|
        c = tx.connection
        changed = c.exec("UPDATE billing_accounts SET pro_key_ttl_days=$2 WHERE organization_id=$1", org_id, days).rows_affected
        raise Failure.new(404, "organization_not_found") if changed.zero?
        c.exec(
          "INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'platform.pro_key_ttl', $3)",
          org_id, actor, days.nil? ? "cleared" : days.to_s
        )
      end
    end

    # Revokes (or restores) a deployment's Pro entitlement. Platform-admin only; audited. Takes effect at the next
    # renewal: the heartbeat then returns no Pro token, so Pro features switch off after the in-process token's
    # grace; Core keeps working.
    def platform_set_pro_revoked(deployment_id : UUID, revoked : Bool, actor : String = "platform-admin") : Nil
      @db.transaction do |tx|
        c = tx.connection
        changed = c.exec(
          "UPDATE licensed_deployments SET pro_revoked_at=#{revoked ? "now()" : "NULL"} WHERE id=$1",
          deployment_id
        ).rows_affected
        raise Failure.new(404, "deployment_not_found") if changed.zero?
        c.exec(
          "INSERT INTO control_audit(organization_id, actor, action, outcome) SELECT organization_id, $1, $2, 'success' FROM licensed_deployments WHERE id=$3",
          actor, revoked ? "platform.pro.revoke:#{deployment_id}" : "platform.pro.restore:#{deployment_id}", deployment_id
        )
      end
    end

    # Issues the trial Pro token for a signed-in account's organization, to set as `JOOBQ_PRO_LICENSE`: 14 days, once
    # per organisation (`pro_trial_issued_at`), bound to the organization (`sub`). There is no free developer key.
    # Audited. Raises when the portal has no signing key, or when the trial was already used.
    def issue_account_pro_token(org_id : UUID, kind : String, actor : String, now : Time = Time.utc) : NamedTuple(token: String, type: String, tier: String, expires_at: Time)
      issuer = @pro_issuer || raise Failure.new(503, "pro_signing_unavailable")
      case kind
      when "trial"
        token = nil.as(String?)
        @db.transaction do |tx|
          c = tx.connection
          c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74823))", org_id.to_s)
          # Upsert the billing row if absent (an org that never paid can still start one trial), then claim it once.
          c.exec("INSERT INTO billing_accounts(organization_id, customer_id) VALUES ($1,$2) ON CONFLICT(organization_id) DO NOTHING", org_id, Ledger.manual_customer(org_id))
          used = c.query_one?("SELECT pro_trial_issued_at IS NOT NULL FROM billing_accounts WHERE organization_id=$1 FOR UPDATE", org_id, as: Bool)
          raise Failure.new(409, "pro_trial_already_used") if used
          c.exec("UPDATE billing_accounts SET pro_trial_issued_at=$2 WHERE organization_id=$1", org_id, now)
          token = issuer.mint_trial(org_id.to_s, now: now)
          c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'pro.key.trial', 'success')", org_id, actor)
        end
        {token: token.not_nil!, type: "trial", tier: "trial", expires_at: now + ProToken::TRIAL_LIFETIME}
      else
        raise Failure.new(422, "invalid_pro_key_type")
      end
    end

    # Check-ins are 15 minutes apart: an instance that reported within this window is still running.
    CONCURRENT_WINDOW = 1.hour

    # Recent Pro usage reports across all deployments, with anomaly flags computed on read (advisory only).
    def pro_usage_reports(limit : Int32 = 200) : Array(Records::ProUsageReport)
      limit = limit.clamp(1, 1000)
      # The most recent report per instance, so the platform admin sees one row per instance.
      sql = <<-SQL
        SELECT DISTINCT ON (r.deployment_id, r.instance_id)
               r.id, r.organization_id, o.name, r.deployment_id, COALESCE(d.name, ''),
               r.instance_id, r.worker_count, r.features, r.source_ip, r.pro_active, r.reported_at,
               COALESCE(d.max_deployments_hint, 0)
        FROM pro_usage_reports r
        JOIN organizations o ON o.id = r.organization_id
        LEFT JOIN (
          SELECT ld.id, ld.name, COALESCE(b.max_deployments, 1) AS max_deployments_hint
          FROM licensed_deployments ld
          LEFT JOIN billing_accounts b ON b.organization_id = ld.organization_id
        ) d ON d.id = r.deployment_id
        ORDER BY r.deployment_id, r.instance_id, r.reported_at DESC
        LIMIT $1
      SQL
      rows = @db.query_all(sql, limit) do |rs|
        {
          id:              rs.read(Int64),
          organization_id: rs.read(UUID),
          organization:    rs.read(String),
          deployment_id:   rs.read(UUID),
          deployment_name: rs.read(String),
          instance_id:     rs.read(String),
          worker_count:    rs.read(Int32),
          features:        rs.read(String),
          source_ip:       rs.read(String?),
          pro_active:      rs.read(Bool),
          reported_at:     rs.read(Time),
          servers:         rs.read(Int32),
        }
      end

      # Per-deployment anomaly inputs: the instances running at the same time (those that checked in within
      # `CONCURRENT_WINDOW`; an instance id is host and pid, so every restart makes a new one, and counting old ones
      # would flag every deployment that ever restarted) and the distinct source networks they report from.
      since = Time.utc - CONCURRENT_WINDOW
      by_dep = rows.select { |r| r[:reported_at] >= since }.group_by { |r| r[:deployment_id] }
      rows.map do |r|
        dep_rows = by_dep[r[:deployment_id]]? || [] of typeof(r)
        instance_count = dep_rows.map { |x| x[:instance_id] }.uniq.size
        network_count = dep_rows.compact_map { |x| x[:source_ip] }.uniq.size
        flags = [] of String
        flags << "instances_exceed_servers" if r[:servers] > 0 && instance_count > r[:servers]
        flags << "multiple_networks" if network_count > 1
        # The deployment reported Pro feature usage although the portal issued no Pro token (revoked / lapsed).
        flags << "pro_without_entitlement" if !r[:pro_active] && !r[:features].split(',').reject(&.empty?).empty?
        Records::ProUsageReport.new(
          organization_id: r[:organization_id],
          organization: r[:organization],
          deployment_id: r[:deployment_id],
          deployment_name: r[:deployment_name],
          instance_id: r[:instance_id],
          worker_count: r[:worker_count],
          features: r[:features].split(',').reject(&.empty?),
          pro_active: r[:pro_active],
          reported_at: r[:reported_at],
          servers: r[:servers],
          instance_count: instance_count,
          flags: flags,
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
