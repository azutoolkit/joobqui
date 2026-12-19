require "./pro_issuer"
require "./installation_key"
require "./licence_notices"

module JoobQUI::Licensing
  # One bounded control-plane pool. All ownership predicates are explicit;
  # the customer Redis connection never participates in identity or billing.
  class Ledger < LicenseStore
    alias Records = JoobQUI::ControlPlane::Records

    Log = ::Log.for("joobqui.licensing.ledger")

    # How long a paid period runs past its end, and how long an active subscription whose renewal invoice is not
    # charged yet stays active (see `update`). Stripe charges about an hour after the period starts.
    RENEWAL_MARGIN = 24.hours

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

    # Platform setting `JOOBQUI_INSTANCE_LIMIT_ENFORCE` (on unless set to false): instances above a licence's limit get
    # no Pro key (used only by builds before 0.9.0). They keep their licence, so the console goes on working.
    property enforce_instance_limit : Bool

    def initialize(@db : DB::Database, @max_deployments : Int32 = 1, identity : JoobQUI::Identity::Runtime? = nil, @grace_days : Int32 = 7, pro_issuer : ProIssuer? = nil, env = ENV)
      raise Failure.new(503, "invalid_deployment_limit") unless (1..100).includes?(@max_deployments)
      @enforce_instance_limit = !%w[0 false no off].includes?(env["JOOBQUI_INSTANCE_LIMIT_ENFORCE"]?.try(&.strip.downcase))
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

    def record_billing(actor : Actor, action : String, detail : String) : Nil
      @db.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, $3, $4)", actor.organization_id, "account:#{actor.account_id}", action, detail)
    end

    def platform_admin?(account_id : Int64) : Bool
      @db.query_one?("SELECT platform_admin FROM accounts WHERE id=$1", account_id, as: Bool) == true
    end

    def eligible?(org : UUID) : Bool
      @db.query_one?(
        "SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false AND (manual_override=true OR #{RUNNING_TRIAL} OR verified_at>now()-interval '90 seconds')",
        org, as: Bool
      ) == true
    end

    # A trial that is running: it has an end in the future and no subscription or grant has replaced it. Stripe has
    # nothing to verify about it, so it counts as verified.
    RUNNING_TRIAL = "(trial_until IS NOT NULL AND trial_until>now() AND subscription_id IS NULL AND manual_override=false)"
    # A trial's Pro key lives a day and is renewed at each check-in: a host clock set back buys at most that day.
    TRIAL_KEY_TTL = 1.day

    def trial?(org : UUID) : Bool
      @db.query_one?("SELECT true FROM billing_accounts WHERE organization_id=$1 AND #{RUNNING_TRIAL}", org, as: Bool) == true
    end

    def update(evidence : Subscription) : Nil
      @db.transaction { |tx| update(evidence, tx.connection) }
    end

    def update(evidence : Subscription, sql : DB::Connection) : Nil
      row = sql.query_one?("SELECT organization_id,subscription_id,state,paid_until,manual_override,extra_deployments,in_arrears FROM billing_accounts WHERE customer_id=$1 FOR UPDATE", evidence.customer_id, as: {UUID, String?, String, Time?, Bool, Int32, Bool}) || return
      # Manual override protection: do not let Stripe overwrite manual grant
      return if row[4]
      # A running trial ends by its date or by a paid subscription, never by an unpaid one: a Checkout that was started
      # and not finished must not lock the server that is being tried.
      return if !evidence.eligible && row[1].nil? && trial?(row[0])

      return unless row[1].nil? || row[1] == evidence.subscription_id || evidence.eligible
      state = evidence.eligible ? "active" : "unverified"
      # Stripe charges a renewal about an hour after the period ends, so a licence that stopped at the period's last
      # second would lock every customer out at every renewal. A paid period therefore runs RENEWAL_MARGIN longer.
      paid_until = evidence.eligible ? evidence.paid_until + RENEWAL_MARGIN : evidence.paid_until
      # The renewal invoice exists but is not charged yet: keep an active subscription active for the same margin,
      # counted from the new period's start (the old period's end), so repeated events never extend it.
      if !evidence.eligible && row[2] == "active" && row[1] == evidence.subscription_id && (renewal = evidence.renewal_since)
        margin_end = renewal + RENEWAL_MARGIN
        if margin_end > Time.utc
          state = "active"
          paid_until = margin_end
        end
      end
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
      in_arrears = state == "active" && !evidence.eligible && !evidence.arrears_since.nil?
      tier = evidence.tier
      tier_limits = Tier.limits_for(tier)
      # Extras ride only on a tier that sells them (Pro): a move to one that sells none clears them.
      extras = Tier.parse(tier).sells_extra_deployments? ? row[5] : 0

      sql.exec(
        "UPDATE billing_accounts SET subscription_id=$2,state=$3,paid_until=$4,tier=$5,max_users=$6,max_deployments=$7::int + $10::int,sso_allowed=$8,in_arrears=$9,verified_at=now(),extra_deployments=$10,trial_until=NULL WHERE customer_id=$1",
        evidence.customer_id,
        evidence.subscription_id,
        state,
        paid_until,
        tier,
        tier_limits[:max_users],
        tier_limits[:max_deployments],
        tier_limits[:sso_allowed],
        in_arrears,
        extras
      )
      audit_extras(sql, row[0], "stripe", row[5], extras) if extras != row[5]
      if row[1] != evidence.subscription_id || row[2] != state || row[3] != paid_until
        outcome = state == "active" && !evidence.eligible ? (evidence.arrears_since ? "grace" : "renewing") : state
        sql.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'stripe',$2,$3)", row[0], "billing.subscription:#{evidence.subscription_id}", outcome)
      end
      notify_billing(row[0], was_active: row[2] == "active" && row[1] == evidence.subscription_id, was_in_arrears: row[6], state: state, in_arrears: in_arrears, paid_until: paid_until)
    end

    # The two changes of a subscription its organization's admins must hear about, each mailed once because each is a
    # change of the stored row: a renewal payment that failed (the grace period starts), and a licence that stopped
    # being active (cancelled, refunded, disputed, or the grace ran out). Stripe's own mails reach only the payer.
    private def notify_billing(org : UUID, *, was_active : Bool, was_in_arrears : Bool, state : String, in_arrears : Bool, paid_until : Time?) : Nil
      day = paid_until.try(&.to_utc.to_s("%Y-%m-%d (UTC)")) || "now"
      if in_arrears && !was_in_arrears
        notices.try &.notify(LicenceNotices::Notice.new("payment_failed", org, [{"Licence active until", day}]))
      elsif was_active && state != "active"
        notices.try &.notify(LicenceNotices::Notice.new("licence_lapsed", org, [{"Time", Time.utc.to_s("%Y-%m-%d %H:%M UTC")}]))
      end
    rescue ex
      Log.warn { "billing_notice_failed (#{ex.class.name})" }
    end

    def status(org : UUID) : String
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.state) || "unlicensed"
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

    def record_terms_acceptance(customer : String, version : String, email : String?) : Nil
      @db.transaction do |tx|
        c = tx.connection
        if organization = c.query_one?("SELECT organization_id FROM billing_accounts WHERE customer_id=$1", customer, as: UUID)
          ControlPlane::TermsAcceptances.record(c, organization, "checkout", email: email, version: version)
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
                    # Evidence that names another customer is a reason to stop trusting the row. Stripe not answering
                    # is not: the row keeps its state (a paying customer stays licensed), loses only its "verified"
                    # mark so the next refresh asks again, and the event is not recorded, so Stripe sends it again.
                    if ex.code == "billing_customer_mismatch"
                      c.exec("UPDATE billing_accounts SET state='unverified',verified_at=NULL WHERE customer_id=$1 AND manual_override=false", customer)
                    else
                      c.exec("UPDATE billing_accounts SET verified_at=NULL WHERE customer_id=$1 AND manual_override=false", customer)
                    end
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
      person_admin!(actor) # an automation client connects no server: a person approves each one
      raise Failure.new(402, "paid_license_required") unless eligible?(actor.organization_id)
      normalized = Licensing.origin(origin)
      secret, id = Random::Secure.hex(32), UUID.random
      tier = "pro"
      max_users = 0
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
      deployment = Deployment.new(id, actor.organization_id, normalized, false, name)
      email = @db.query_one?("SELECT email FROM accounts WHERE id=$1", actor.account_id, as: String) || "account #{actor.account_id}"
      notify(Connection.new(deployment, smart_token, false), "connected", nil, "#{email} (registered by API)")

      {deployment, secret, smart_token}
    rescue CQL::Postgres::UniqueViolation
      raise Failure.new(409, "deployment_already_registered")
    end

    def rotate_secret(actor : Actor, id : UUID) : {Deployment, String, String}
      person_admin!(actor) # the answer carries the server's new secret
      rotation(actor, id, apply: true)
    end

    # New credentials for deployment *id*: the secret and the licence key minted with it. With *apply* the deployment
    # switches to them now (the old secret stops working); without, nothing changes yet (a reconnect applies them when
    # the server collects its licence, `connect_deployment`).
    private def rotation(actor : Actor, id : UUID, apply : Bool) : {Deployment, String, String}
      admin(actor)
      raise Failure.new(402, "paid_license_required") unless eligible?(actor.organization_id)

      new_secret = Random::Secure.hex(32)
      origin = ""
      name = ""
      tier = "pro"
      max_users = 0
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

    # A deployment turning itself off ("Disconnect" in its console), authenticated by its own credentials (and its
    # installation key's signature once it registered one).
    def self_disable(deployment_id : UUID, secret : String, signature : CheckinSignature? = nil) : Nil
      row = @db.query_one?("SELECT organization_id, secret_hash, installation_key FROM licensed_deployments WHERE id=$1 AND disabled_at IS NULL", deployment_id, as: {UUID, String, String?})
      raise Failure.new(401, "unauthorized") unless row && Crypto::Subtle.constant_time_compare(sha(secret), row[1])
      verify_signature!(deployment_id, row[2], "/v1/licensing/self/disable", signature)
      @db.transaction do |tx|
        c = tx.connection
        c.exec("UPDATE licensed_deployments SET disabled_at=now() WHERE id=$1", deployment_id)
        c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", deployment_id.to_s)
        Records::ControlAudit.insert(c).values(organization_id: row[0].to_s, actor: "deployment:#{deployment_id}", action: "license.deployment.self_disable:#{deployment_id}", outcome: "success").commit
      end
    end

    # A deployment that registered an installation key must sign its check-ins with it: a stolen secret alone no longer
    # checks in. Without a key (a server connected by an older version) the secret alone still does, until it reconnects.
    private def verify_signature!(deployment_id : UUID, public_key : String?, path : String, signature : CheckinSignature?) : Nil
      key = public_key || return
      if reason = InstallationKey.refusal(key, deployment_id.to_s, path, signature)
        raise Failure.new(401, reason)
      end
      sig = signature.not_nil!
      @db.exec("DELETE FROM licensed_checkin_nonces WHERE deployment_id=$1 AND seen_at < now() - interval '15 minutes'", deployment_id)
      fresh = @db.exec("INSERT INTO licensed_checkin_nonces(deployment_id, nonce) VALUES ($1,$2) ON CONFLICT DO NOTHING", deployment_id, sig.nonce).rows_affected == 1
      raise Failure.new(401, "signature_replayed") unless fresh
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
      signature : CheckinSignature? = nil,
    ) : Entitlement
      dep_row = @db.query_one?(
        "SELECT organization_id, origin, secret_hash, disabled_at, name, pro_revoked_at, installation_key, limit_exceeded_checkins FROM licensed_deployments WHERE id=$1",
        deployment_id,
        as: {UUID, String, String, Time?, String, Time?, String?, Int32}
      )
      raise Failure.new(401, "unauthorized") if dep_row.nil?

      # Constant-time comparison against SHA-256 hash
      raise Failure.new(401, "unauthorized") unless Crypto::Subtle.constant_time_compare(sha(secret), dep_row[2])
      verify_signature!(deployment_id, dep_row[6], "/v1/licensing/heartbeat", signature)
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
      billing_row = @db.query_one?(
        "SELECT state, paid_until, financial_hold, tier, max_users, max_deployments, sso_allowed, pro_key_ttl_days, max_instances, in_arrears, #{RUNNING_TRIAL} FROM billing_accounts WHERE organization_id=$1",
        org_id,
        as: {String, Time?, Bool, String, Int32, Int32, Bool, Int32?, Int32?, Bool, Bool}
      )
      raise Failure.new(402, "subscription_unpaid") if billing_row.nil?

      state = billing_row[0]
      paid_until = billing_row[1]
      financial_hold = billing_row[2]
      tier = billing_row[3]
      max_users = billing_row[4]
      max_deployments = billing_row[5] > 0 ? billing_row[5] : @max_deployments
      sso_allowed = billing_row[6]
      pro_ttl_days = billing_row[7] || @pro_ttl_default
      instance_limit = billing_row[8] || (Tier.parse?(tier).try(&.default_max_instances) || 0)

      if financial_hold || paid_until.nil? || paid_until <= now || state != "active"
        raise Failure.new(402, "subscription_unpaid")
      end

      effective_paid_until = paid_until.not_nil!

      # A licence covers its oldest `max_deployments` servers. The slots are checked when a server connects, but a plan
      # can shrink afterwards (a downgrade): the servers beyond the new number stop being renewed here, newest first.
      older = @db.query_one(
        "SELECT count(*) FROM licensed_deployments o JOIN licensed_deployments d ON d.id=$2 WHERE o.organization_id=$1 AND o.disabled_at IS NULL AND (o.created_at,o.id) < (d.created_at,d.id)",
        org_id, deployment_id, as: Int64)
      raise Failure.new(402, "deployment_limit_exceeded") if older >= max_deployments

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
      # Like the signal, enforcement needs the limit exceeded at the previous check-in too: a restart never trips it.
      over_limit = dep_row[7] >= 1 && instance_over_limit?(deployment_id, instance_id, instance_limit)
      pro_token = nil.as(String?)
      # Hard enforcement (a platform setting, off by default): an instance above the limit keeps its licence but gets no
      # Pro key. Off, it is only flagged and notified (replicas and blue/green deploys must keep working).
      if !pro_revoked && !(over_limit && @enforce_instance_limit) && (issuer = @pro_issuer) && billing_row[10]
        # A trial's key: bound to this server like a paid one, a day long, never past the trial's end, no grace.
        pro_token = issuer.mint_trial(org_id.to_s, deployment: deployment_id.to_s, expires_at: {now + TRIAL_KEY_TTL, effective_paid_until}.min, now: now)
      elsif !pro_revoked && !(over_limit && @enforce_instance_limit) && (issuer = @pro_issuer)
        pro_token = issuer.mint_paid(
          subject: org_id.to_s,
          deployment: deployment_id.to_s,
          tier: tier,
          servers: max_deployments,
          paid_until: effective_paid_until,
          ttl_days: pro_ttl_days,
          # In arrears `paid_until` already is the end of the grace: the key does not get the grace a second time.
          grace_days: billing_row[9] ? 0 : @grace_days,
          now: now,
        )
      end

      record_pro_usage(org_id, deployment_id, instance_id, worker_count, pro_features, source_ip, pro_active: !pro_token.nil?)
      watch_instances(org_id, deployment_id, dep_row[4], dep_row[1], instance_limit) if instance_id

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

    # Whether *instance_id* would be one more than *limit* instances of this deployment running at the same time
    # (checked in within `CONCURRENT_WINDOW`). Instances already running keep their place.
    private def instance_over_limit?(deployment_id : UUID, instance_id : String?, limit : Int32) : Bool
      return false if limit <= 0 || instance_id.nil?
      running = @db.query_all(
        "SELECT instance_id FROM pro_usage_reports WHERE deployment_id=$1 AND reported_at > now() - make_interval(secs => $2) GROUP BY instance_id ORDER BY min(reported_at) LIMIT $3",
        deployment_id, CONCURRENT_WINDOW.total_seconds, limit, as: String)
      running.size >= limit && !running.includes?(instance_id)
    rescue
      false
    end

    # The copy signals of one deployment over the last hour: more instances than its limit, or more than one network.
    # Recorded on the deployment for its organization's licensing page, and mailed to the organization's admins and the
    # platform admins at most once a day per deployment. Best effort: never fails a check-in.
    private def watch_instances(org : UUID, deployment_id : UUID, name : String, origin : String, limit : Int32) : Nil
      instances = @db.query_one(
        "SELECT count(DISTINCT instance_id) FROM pro_usage_reports WHERE deployment_id=$1 AND reported_at > now() - make_interval(secs => $2)",
        deployment_id, CONCURRENT_WINDOW.total_seconds, as: Int64)
      addresses = @db.query_all(
        "SELECT DISTINCT source_ip FROM pro_usage_reports WHERE deployment_id=$1 AND reported_at > now() - make_interval(secs => $2) AND source_ip IS NOT NULL",
        deployment_id, CONCURRENT_WINDOW.total_seconds, as: String)
      networks = Ledger.networks(addresses)
      exceeded = limit > 0 && instances > limit
      # Raised from the second check-in in a row that sees it, so one late report of a stopped instance does not count.
      streak = @db.query_one(
        "UPDATE licensed_deployments SET limit_exceeded_checkins=CASE WHEN $2 THEN limit_exceeded_checkins + 1 ELSE 0 END WHERE id=$1 RETURNING limit_exceeded_checkins",
        deployment_id, exceeded, as: Int32)
      flags = [] of String
      flags << "instance_limit_exceeded" if exceeded && streak >= 2
      # A weak signal (shown, never mailed): one installation can check in from IPv4 and IPv6, or through a NAT pool.
      flags << "multiple_networks" if networks > 1
      return if flags.empty?
      @db.exec("UPDATE licensed_deployments SET anomaly_flags=$2, anomaly_seen_at=now() WHERE id=$1", deployment_id, flags.join(','))
      return unless flags.includes?("instance_limit_exceeded")
      claimed = @db.exec(
        "UPDATE licensed_deployments SET anomaly_notified_at=now() WHERE id=$1 AND (anomaly_notified_at IS NULL OR anomaly_notified_at < now() - interval '1 day')",
        deployment_id).rows_affected == 1
      return unless claimed
      notices.try &.notify(LicenceNotices::Notice.new("anomaly", org, [
        {"Server", name.presence || "(no name)"},
        {"Address", origin},
        {"Installations in the last hour", instances.to_s},
        {"Instance limit", limit.to_s},
        {"Time", Time.utc.to_s("%Y-%m-%d %H:%M UTC")},
      ], platform: true))
    rescue ex
      Log.warn { "instance_watch_failed (#{ex.class.name})" }
    end

    # Distinct networks among *addresses*, counted per family (IPv4 /24, IPv6 /48), so one installation seen over IPv4
    # and IPv6, or through addresses of one NAT pool, is one network.
    def self.networks(addresses : Array(String)) : Int32
      v4 = Set(String).new
      v6 = Set(String).new
      addresses.each do |address|
        if address.includes?(':')
          v6 << address.split(':').first(3).join(':').downcase
        else
          v4 << address.split('.').first(3).join('.')
        end
      end
      {v4.size, v6.size}.max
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
          anomaly_flags: (seen = record.anomaly_seen_at) && seen > Time.utc - 1.day ? record.anomaly_flags.to_s.split(',').reject(&.empty?) : [] of String,
          signed_checkins: !record.installation_key.nil?,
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
               COALESCE(b.tier, 'pro'),
               COALESCE(b.state, 'unlicensed'),
               COALESCE(b.max_users, 0),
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

    # Sets (or clears, with nil: the tier's default) an organization's soft limit of instances per licence; 0 is
    # unlimited. Platform-admin only; audited.
    def platform_set_instance_limit(org_id : UUID, limit : Int32?, actor : String = "platform-admin") : Nil
      raise Failure.new(422, "invalid_instance_limit") if limit && !(0..1000).includes?(limit)
      @db.transaction do |tx|
        c = tx.connection
        changed = c.exec("UPDATE billing_accounts SET max_instances=$2 WHERE organization_id=$1", org_id, limit).rows_affected
        raise Failure.new(404, "organization_not_found") if changed.zero?
        c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'platform.instance_limit', $3)", org_id, actor, limit.nil? ? "cleared" : limit.to_s)
      end
    end

    # Sets how many deployments an organization has beyond its tier's (Pro: extra production deployments, sold by hand
    # as an add-on item on its subscription). `max_deployments`, the limit every reader uses, is rewritten with it under
    # the row lock `update` takes. A manual licence keeps its own number, so it is refused, and only Pro sells extras, as many
    # as asked up to `EXTRA_DEPLOYMENTS_CEILING` (a typo guard, 422 `invalid_extra_deployments` above it; Pro has no product
    # cap). Enterprise beyond its 100 is a custom quote, set with the platform override. The grant outlives a cancelled subscription: set
    # 0 to remove it; `update` clears it when the tier becomes Enterprise. Audited as `old->new`.
    def platform_set_extra_deployments(org_id : UUID, extra : Int32, actor : String = "platform-admin") : NamedTuple(extra_deployments: Int32, max_deployments: Int32)
      raise Failure.new(422, "invalid_extra_deployments") unless (0..EXTRA_DEPLOYMENTS_CEILING).includes?(extra)
      limit = 0
      @db.transaction do |tx|
        c = tx.connection
        row = c.query_one?("SELECT tier, extra_deployments, manual_override FROM billing_accounts WHERE organization_id=$1 FOR UPDATE", org_id, as: {String, Int32, Bool})
        unless row
          known = c.query_one?("SELECT 1 FROM organizations WHERE id=$1", org_id, as: Int32)
          raise Failure.new(404, known ? "billing_account_not_found" : "organization_not_found")
        end
        raise Failure.new(409, "manual_override_active") if row[2]
        tier = Tier.parse(row[0])
        raise Failure.new(409, "extra_deployments_pro_only") if extra > 0 && tier != Tier::Pro
        limit = Tier.limits_for(row[0])[:max_deployments] + extra
        c.exec("UPDATE billing_accounts SET extra_deployments=$2, max_deployments=$3 WHERE organization_id=$1", org_id, extra, limit)
        audit_extras(c, org_id, actor, row[1], extra)
      end
      {extra_deployments: extra, max_deployments: limit}
    end

    # Revokes (or restores) a deployment's Pro entitlement. Platform-admin only; audited. Takes effect at the next
    # renewal: the heartbeat then returns no Pro token. Only a server or worker built before 0.9.0 is affected (its
    # Pro features switch off after the grace of the token it holds); later builds do not use the token.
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
    def issue_account_pro_token(org_id : UUID, kind : String, actor : String, now : Time = Time.utc) : NamedTuple(token: String?, type: String, tier: String, expires_at: Time)
      raise Failure.new(503, "pro_signing_unavailable") unless @pro_issuer
      raise Failure.new(422, "invalid_pro_key_type") unless kind == "trial"
      ends = now + ProToken::TRIAL_LIFETIME
      limits = Tier.limits_for("pro")
      @db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74823))", org_id.to_s)
        # Upsert the billing row if absent (an org that never paid can still start one trial), then claim it once.
        c.exec("INSERT INTO billing_accounts(organization_id, customer_id) VALUES ($1,$2) ON CONFLICT(organization_id) DO NOTHING", org_id, Ledger.manual_customer(org_id))
        used, licensed = c.query_one("SELECT pro_trial_issued_at IS NOT NULL, (state='active' AND paid_until IS NOT NULL AND paid_until>now()) FROM billing_accounts WHERE organization_id=$1 FOR UPDATE", org_id, as: {Bool, Bool})
        raise Failure.new(409, "pro_trial_already_used") if used
        # An organization that pays (or holds a granted licence) has nothing to try, and a trial must not replace it.
        raise Failure.new(409, "subscription_already_active") if licensed
        # The trial is a licence with an end date: Pro's limits, one server, no subscription. Servers connect and check
        # in under it like under a paid licence, and get a Pro key bound to them (`heartbeat`).
        c.exec(
          "UPDATE billing_accounts SET pro_trial_issued_at=$2, trial_until=$3, paid_until=$3, state='active', tier='pro', max_users=$4, max_deployments=1, sso_allowed=false, in_arrears=false, verified_at=now() WHERE organization_id=$1",
          org_id, now, ends, limits[:max_users])
        c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'pro.key.trial', 'success')", org_id, actor)
      end
      notices.try &.notify(LicenceNotices::Notice.new("trial_started", org_id, [{"Trial ends", ends.to_utc.to_s("%Y-%m-%d (UTC)")}]))
      # No key is handed out: an unbound key ran on any number of servers, for as long as the host clock said.
      {token: nil, type: "trial", tier: "pro", expires_at: ends}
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
               COALESCE(d.max_deployments_hint, 0), COALESCE(d.tier, 'pro'), d.max_instances
        FROM pro_usage_reports r
        JOIN organizations o ON o.id = r.organization_id
        LEFT JOIN (
          SELECT ld.id, ld.name, COALESCE(b.max_deployments, 1) AS max_deployments_hint, b.tier, b.max_instances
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
          tier:            rs.read(String),
          max_instances:   rs.read(Int32?),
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
        network_count = Ledger.networks(dep_rows.compact_map { |x| x[:source_ip] }.uniq)
        flags = [] of String
        flags << "instances_exceed_servers" if r[:servers] > 0 && instance_count > r[:servers]
        flags << "multiple_networks" if network_count > 1
        limit = r[:max_instances] || (Tier.parse?(r[:tier]).try(&.default_max_instances) || 0)
        flags << "instance_limit_exceeded" if limit > 0 && instance_count > limit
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

    private def audit_extras(c, org_id : UUID, actor : String, from : Int32, to : Int32) : Nil
      c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'platform.extra_deployments', $3)", org_id, actor, "#{from}->#{to}")
    end

    private def sha(value)
      Digest::SHA256.hexdigest(value)
    end
  end
end

require "./ledger_connect"
