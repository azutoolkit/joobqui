require "../../models/control_plane"
require "digest/sha256"
require "base64"
require "crypto/subtle"
require "./contracts"
require "../identity/runtime"

module JoobQUI::Licensing
  # One bounded control-plane pool. All ownership predicates are explicit;
  # the customer Redis connection never participates in identity or billing.
  class Ledger < LicenseStore
    alias Records = JoobQUI::ControlPlane::Records
    SESSION_VALID = <<-SQL
      EXISTS(SELECT 1 FROM control_browser_sessions b WHERE b.token_hash=$1 AND b.account_id=$2
      AND b.revoked_at IS NULL AND b.expires_at>now() AND b.environment_id IS NULL
      AND (b.organization_id IS NULL OR b.organization_id=$3)
      AND (EXISTS(SELECT 1 FROM control_tokens t WHERE t.token_hash=b.source_token_hash AND t.account_id=b.account_id
      AND t.organization_id=$3 AND t.environment_id IS NULL AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at>now()))
      OR EXISTS(SELECT 1 FROM control_sessions s WHERE s.token_hash=b.source_token_hash AND s.account_id=b.account_id AND s.revoked_at IS NULL AND s.expires_at>now())))
      SQL

    def initialize(@db : DB::Database, @max_deployments : Int32 = 1, @identity : JoobQUI::Identity::Runtime? = nil)
      raise Failure.new(503, "invalid_deployment_limit") unless (1..100).includes?(@max_deployments)
    end

    def customer(org : UUID) : String?
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.customer_id)
    end

    def attach_customer(org : UUID, customer : String) : String
      Records::BillingAccount.insert(@db).values(organization_id: org.to_s, customer_id: customer).on_conflict(:organization_id).do_nothing.commit
      self.customer(org).not_nil!
    end

    def subscription_id(org : UUID) : String?
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.subscription_id)
    end

    def stale?(org : UUID, sql : DB::Database | DB::Connection = @db) : Bool
      sql.query_one?("SELECT verified_at IS NULL OR verified_at<now()-interval '60 seconds' FROM billing_accounts WHERE organization_id=$1", org, as: Bool) != false
    end

    def eligible?(org : UUID) : Bool
      @db.query_one?("SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false AND verified_at>now()-interval '90 seconds'", org, as: Bool) == true
    end

    def update(evidence : Subscription) : Nil
      @db.transaction { |tx| update(evidence, tx.connection) }
    end

    def update(evidence : Subscription, sql : DB::Connection) : Nil
      row = sql.query_one?("SELECT organization_id,subscription_id,state,paid_until FROM billing_accounts WHERE customer_id=$1 FOR UPDATE", evidence.customer_id, as: {UUID, String?, String, Time?}) || return
      return unless row[1].nil? || row[1] == evidence.subscription_id || evidence.eligible
      state = evidence.eligible ? "active" : "unverified"
      sql.exec("UPDATE billing_accounts SET subscription_id=$2,state=$3,paid_until=$4,verified_at=now() WHERE customer_id=$1", evidence.customer_id, evidence.subscription_id, state, evidence.paid_until)
      if row[1] != evidence.subscription_id || row[2] != state || row[3] != evidence.paid_until
        sql.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'stripe',$2,$3)", row[0], "billing.subscription:#{evidence.subscription_id}", state)
      end
    end

    def status(org : UUID) : String
      Records::BillingAccount.on(@db).where(organization_id: org.to_s).first.try(&.state) || "unlicensed"
    end

    def customer_subscription(customer : String, sql : DB::Database | DB::Connection = @db) : String?
      Records::BillingAccount.on(sql).where(customer_id: customer).first.try(&.subscription_id)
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
        row = c.query_one?("SELECT customer_id,subscription_id FROM billing_accounts WHERE organization_id=$1 FOR UPDATE", org, as: {String, String?})
        if row && stale?(org, c)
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
            row = c.query_one?("SELECT organization_id,subscription_id FROM billing_accounts WHERE customer_id=$1 FOR UPDATE", customer, as: {UUID, String?})
            if row
              target = subscription || row[1]
              if target
                begin
                  evidence = yield target
                  raise Failure.new(503, "billing_customer_mismatch") unless evidence.customer_id == customer
                  update(evidence, c)
                rescue ex : Failure
                  failure = ex
                  # Signed billing changes invalidate old evidence while Stripe
                  # is unavailable. Do not acknowledge the event; a retry can
                  # reconcile it, and normal reads also retry canonical evidence.
                  if subscription.nil? || row[1].nil? || row[1] == subscription
                    c.exec("UPDATE billing_accounts SET state='unverified',verified_at=NULL WHERE customer_id=$1", customer)
                    c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,'stripe','billing.verification','unavailable')", row[0])
                  end
                end
              end
            end
          end
          Records::BillingEvent.insert(c).values(event_id: id).commit unless failure
        end
      end
      raise failure.not_nil! if failure
    end

    def register(actor : Actor, origin : String) : {Deployment, String}
      admin(actor)
      raise Failure.new(402, "paid_license_required") unless eligible?(actor.organization_id)
      normalized = Licensing.origin(origin)
      secret, id = Random::Secure.hex(32), UUID.random
      @db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74822))", actor.organization_id.to_s)
        raise Failure.new(409, "deployment_limit_reached") if c.query_one("SELECT count(*) FROM licensed_deployments WHERE organization_id=$1 AND disabled_at IS NULL", actor.organization_id, as: Int64) >= @max_deployments
        previous = c.query_one?("SELECT id FROM licensed_deployments WHERE organization_id=$1 AND origin=$2 AND disabled_at IS NOT NULL", actor.organization_id, normalized, as: UUID)
        if previous
          id = previous
          Records::LicensedOauthCode.delete(c).where(deployment_id: id.to_s).commit
          Records::LicensedAccessToken.update(c).set(revoked_at: Records.database_time(c)).where(deployment_id: id.to_s, revoked_at: nil).commit
          c.exec("UPDATE licensed_deployments SET secret_hash=$2,disabled_at=NULL,created_at=now() WHERE id=$1", id, sha(secret))
        else
          Records::LicensedDeployment.insert(c).values(id: id.to_s, organization_id: actor.organization_id.to_s, origin: normalized, secret_hash: sha(secret)).commit
        end
        audit(c, actor, "license.deployment.register", id.to_s)
      end
      {Deployment.new(id, actor.organization_id, normalized), secret}
    rescue CQL::Postgres::UniqueViolation
      raise Failure.new(409, "deployment_already_registered")
    end

    def deployments(org : UUID) : Array(Deployment)
      Records::LicensedDeployment.on(@db).where(organization_id: org.to_s).order(created_at: :desc).limit(25).all.map do |record|
        Deployment.new(record.id!, record.organization_id, record.origin, !record.disabled_at.nil?)
      end
    end

    def disable(actor : Actor, id : UUID) : Nil
      admin(actor)
      @db.transaction do |tx|
        Records::LicensedDeployment.update(tx.connection).set(disabled_at: Records.database_time(tx.connection)).where(organization_id: actor.organization_id.to_s, id: id.to_s).commit
        audit(tx.connection, actor, "license.deployment.disable", id.to_s)
      end
    end

    def deployment(actor : Actor, id : UUID) : Deployment
      raise Failure.new(403, "organization_credential_required") if actor.restricted
      record = Records::LicensedDeployment.on(@db).where(organization_id: actor.organization_id.to_s, id: id.to_s, disabled_at: nil).first || raise Failure.new(404, "deployment_not_found")
      Deployment.new(record.id!, record.organization_id, record.origin)
    end

    def client(id : UUID, secret : String) : Deployment
      raise Failure.new(401, "invalid_client") unless /\A[0-9a-f]{64}\z/.matches?(secret)
      record = Records::LicensedDeployment.on(@db).where(id: id.to_s, disabled_at: nil).first || raise Failure.new(401, "invalid_client")
      raise Failure.new(401, "invalid_client") unless Crypto::Subtle.constant_time_compare(record.secret_hash, sha(secret))
      Deployment.new(id, record.organization_id, record.origin)
    end

    def authorize(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String) : String
      authorize_oidc(actor, id, browser, challenge, state, redirect, "selfhost:operate", "")
    end

    def authorize_oidc(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String, scope : String, nonce : String) : String
      target = deployment(actor, id)
      raise Failure.new(402, "paid_license_required") unless eligible?(target.organization_id)
      raise Failure.new(422, "invalid_authorization_request") unless /\A[A-Za-z0-9_-]{43}\z/.matches?(challenge) && /\A[A-Za-z0-9_-]{32,128}\z/.matches?(state) && redirect == target.callback
      raise Failure.new(401, "browser_session_required") unless session_valid?(sha(browser), actor.account_id, actor.organization_id)
      if scope.split.includes?("openid")
        raise Failure.new(400, "invalid_request") unless authly?(target) && @identity.not_nil!.clients.allowed_scopes?(id.to_s, scope) && /\A[A-Za-z0-9_-]{16,128}\z/.matches?(nonce)
      else
        raise Failure.new(400, "invalid_scope") unless scope == "selfhost:operate"
      end
      @identity.not_nil!.begin_issuance! if authly?(target)
      code = authly?(target) ? Authly::Code.new(id.to_s, scope, redirect, challenge, "S256", "account:#{actor.account_id}", nonce).jwt : Random::Secure.hex(32)
      @db.transaction do |tx|
        Records::LicensedOauthCode.insert(tx).values(code_hash: sha(code), organization_id: actor.organization_id.to_s, deployment_id: id.to_s, account_id: actor.account_id, browser_hash: sha(browser), challenge: challenge, expires_at: Records.database_time(tx.connection) + 60.seconds).commit
        audit(tx.connection, actor, "license.login.authorize", id.to_s)
      end
      target.callback + "?" + URI::Params{"code" => code, "state" => state}.to_s
    end

    def exchange(target : Deployment, code : String, verifier : String, redirect : String) : String
      exchange(target, code, verifier, redirect, "")
    end

    def exchange(target : Deployment, code : String, verifier : String, redirect : String, client_secret : String) : String
      JSON.parse(exchange_response(target, code, verifier, redirect, client_secret))["access_token"].as_s
    end

    def exchange_response(target : Deployment, code : String, verifier : String, redirect : String, client_secret : String) : String
      issued_response = nil.as(String?)
      raise Failure.new(400, "invalid_grant") unless (authly?(target) ? code.bytesize <= 4096 && code.count('.') == 2 : /\A[0-9a-f]{64}\z/.matches?(code)) && /\A[A-Za-z0-9._~-]{43,128}\z/.matches?(verifier) && redirect == target.callback
      raise Failure.new(402, "paid_license_required") unless eligible?(target.organization_id)
      token = Random::Secure.hex(32)
      @db.transaction do |tx|
        c = tx.connection
        row = c.query_one?("DELETE FROM licensed_oauth_codes WHERE code_hash=$1 AND deployment_id=$2 AND organization_id=$3 AND expires_at>now() RETURNING account_id,browser_hash,challenge", sha(code), target.id, target.organization_id, as: {Int64, String, String}) || raise Failure.new(400, "invalid_grant")
        challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
        raise Failure.new(400, "invalid_grant") unless Crypto::Subtle.constant_time_compare(row[2], challenge)
        raise Failure.new(401, "session_revoked") unless session_valid?(row[1], row[0], target.organization_id)
        expires = c.query_one("SELECT LEAST(b.expires_at,ba.paid_until,now()+interval '1 hour',COALESCE(s.expires_at,t.expires_at,b.expires_at)) FROM control_browser_sessions b JOIN billing_accounts ba ON ba.organization_id=$2 LEFT JOIN control_sessions s ON s.token_hash=b.source_token_hash LEFT JOIN control_tokens t ON t.token_hash=b.source_token_hash WHERE b.token_hash=$1", row[1], target.organization_id, as: Time)
        if authly?(target)
          @identity.not_nil!.begin_issuance!
          purpose = "deployments/#{target.id}"
          options = Authly::IssuanceOptions.new(@identity.not_nil!.audience(purpose), expires, {"kind" => "human", "session_hash" => row[1], "purpose" => purpose} of String => Authly::AdditionalClaim)
          issued = Authly.access_token("authorization_code", client_id: target.id.to_s, client_secret: client_secret, code: code, verifier: verifier, redirect_uri: redirect, options: options)
          payload = Authly.jwt_decode(issued.access_token)[0].as_h
          raise Failure.new(400, "invalid_grant") unless payload["sub"].as_s == "account:#{row[0]}"
          @identity.not_nil!.store.store(issued.jti, payload)
          token = issued.access_token
          issued_response = issued.to_json
        end
        Records::LicensedAccessToken.insert(c).values(token_hash: sha(token), organization_id: target.organization_id.to_s, deployment_id: target.id.to_s, account_id: row[0], browser_hash: row[1], expires_at: expires).commit
      end
      issued_response || {access_token: token, token_type: "Bearer", expires_in: 3600, scope: "selfhost:operate"}.to_json
    rescue Authly::Error
      raise Failure.new(400, "invalid_grant")
    end

    def identity(target : Deployment, token : String) : Identity?
      return nil unless eligible?(target.organization_id)
      if token.includes?('.')
        runtime = @identity || return nil
        claims = runtime.verify(token, "deployments/#{target.id}") || return nil
        return nil unless claims.client_id == target.id.to_s && claims["kind"]?.try(&.as_s?) == "human"
      else
        return nil unless /\A[0-9a-f]{64}\z/.matches?(token)
        return nil if @identity && !@identity.not_nil!.legacy!
      end
      row = @db.query_one?("SELECT t.account_id,t.browser_hash,a.username,m.role,LEAST(t.expires_at,ba.paid_until,bs.expires_at) FROM licensed_access_tokens t JOIN billing_accounts ba ON ba.organization_id=t.organization_id JOIN control_browser_sessions bs ON bs.token_hash=t.browser_hash JOIN accounts a ON a.id=t.account_id JOIN organization_memberships m ON m.account_id=t.account_id AND m.organization_id=t.organization_id WHERE t.token_hash=$1 AND t.deployment_id=$2 AND t.organization_id=$3 AND t.revoked_at IS NULL AND t.expires_at>now() AND a.active=true", sha(token), target.id, target.organization_id, as: {Int64, String, String, String, Time}) || return nil
      return nil unless session_valid?(row[1], row[0], target.organization_id)
      Identity.new(row[0].to_s, target.organization_id, target.id, row[2], row[3], row[4].to_unix)
    end

    def revoke(target : Deployment, token : String) : Nil
      Records::LicensedAccessToken.update(@db).set(revoked_at: Records.database_time(@db)).where(token_hash: sha(token), deployment_id: target.id.to_s, organization_id: target.organization_id.to_s).commit
    end

    def admin(actor : Actor) : Nil
      raise Failure.new(403, "admin_required") unless actor.role == "admin" && !actor.restricted
    end

    private def authly?(target : Deployment) : Bool
      protocol = @db.query_one("SELECT auth_protocol FROM licensed_deployments WHERE id=$1 AND disabled_at IS NULL", target.id, as: String)
      if protocol == "authly"
        raise Failure.new(503, "identity_unavailable") unless @identity
        true
      else
        raise Failure.new(401, "legacy_authentication_retired") if @identity && !@identity.not_nil!.legacy!
        false
      end
    end

    private def session_valid?(hash, account, org) : Bool
      if @identity && JoobQUI::Identity::Policy.mfa_required?(@db, account)
        return false unless @db.query_one?("SELECT true FROM accounts WHERE id=$1 AND mfa_enabled=true", account, as: Bool)
      end
      @db.query_one("SELECT #{SESSION_VALID} AND EXISTS(SELECT 1 FROM accounts a JOIN organization_memberships m ON m.account_id=a.id WHERE a.id=$2 AND a.active=true AND a.email_verified=true AND m.organization_id=$3)", hash, account, org, as: Bool)
    end

    private def audit(c, actor, action, resource)
      c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,$2,$3,'success')", actor.organization_id, "account:#{actor.account_id}", "#{action}:#{resource}")
    end

    private def sha(value)
      Digest::SHA256.hexdigest(value)
    end
  end
end
