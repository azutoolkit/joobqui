module JoobQUI::Identity
  enum Kind
    Human
    Machine
    InternalService
  end

  record Subject, kind : Kind, id : String, account_id : Int64? = nil, client_id : UUID? = nil, session_id : String? = nil

  class Runtime
    include Authly::TokenVerifier

    SESSION_VALID = <<-SQL
      EXISTS(SELECT 1 FROM control_browser_sessions b WHERE b.token_hash=$1 AND b.account_id=$2
      AND b.revoked_at IS NULL AND b.expires_at>now() AND b.environment_id IS NULL
      AND (b.organization_id IS NULL OR b.organization_id=$3)
      AND (EXISTS(SELECT 1 FROM control_tokens t WHERE t.token_hash=b.source_token_hash AND t.account_id=b.account_id
      AND t.organization_id=$3 AND t.environment_id IS NULL AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at>now()))
      OR EXISTS(SELECT 1 FROM control_sessions s WHERE s.token_hash=b.source_token_hash AND s.account_id=b.account_id AND s.revoked_at IS NULL AND s.expires_at>now())))
      SQL

    @@current : Runtime?

    def self.current : Runtime?
      @@current
    end

    def self.default(db : DB::Database) : Runtime
      new(db, Settings.current_or_default)
    end

    def self.mfa_required?(db : DB::Database, account : Int64) : Bool
      roles = (ENV["JOOBQUI_MFA_REQUIRED_ROLES"]? || "").split(',').map(&.strip).reject(&.empty?)
      raise ArgumentError.new("Invalid JOOBQUI_MFA_REQUIRED_ROLES") unless roles.all? { |role| %w[admin operator viewer].includes?(role) }
      return false if roles.empty?
      Records::OrganizationMembership.on(db).where(account_id: account).all.any? { |m| roles.includes?(m.role) }
    end

    getter db : DB::Database
    getter settings : Settings
    getter clients : Clients
    getter store : TokenStore
    property billing_refresh : Proc(UUID, Bool)?

    def initialize(@db : DB::Database, @settings : Settings = Settings.current_or_default)
      @store = TokenStore.new(@db)
      @clients = Clients.new(@db)
      configure_authly!
    end

    def configure_authly! : Nil
      AuthlyInitializer.configure(
        settings: settings,
        token_store: @store,
        state_store: StateStore.new(@db),
        clients: @clients,
        owners: Owners.new(@db),
        userinfo: ->(sub : String) : Hash(String, JSON::Any) do
          account = sub.lchop("account:").to_i64? || raise Authly::Error.invalid_token
          acc = Records::Account.on(@db).where(id: account, active: true).first || raise Authly::Error.invalid_token
          {
            "sub"            => JSON::Any.new("account:#{account}"),
            "name"           => JSON::Any.new(acc.username),
            "email"          => JSON::Any.new(acc.email),
            "email_verified" => JSON::Any.new(acc.email_verified),
          }
        end,
        issuance_options: ->(client_id : String, grant_type : String) : Authly::IssuanceOptions do
          begin_issuance!
          case grant_type
          when "client_credentials"
            client = @clients.find(client_id) || raise Authly::Error.unauthorized_client
            if org = client.organization_id
              raise Authly::Error.unauthorized_client unless @db.query_one?("SELECT true FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND a.active=true AND a.email_verified=true", org, client.account_id, as: Bool)
            end
            purpose = client.organization_id ? "api" : "metrics"
            claims = {"kind" => "machine", "client_revision" => client.revision, "purpose" => purpose} of String => Authly::AdditionalClaim
            Authly::IssuanceOptions.new(audience(purpose), Time.utc + 5.minutes, claims)
          when "authorization_code"
            dep = @clients.deployment(client_id) || raise Authly::Error.unauthorized_client
            paid_until = @db.query_one?("SELECT paid_until FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false AND (manual_override=true OR verified_at>now()-interval '90 seconds')", dep[2], as: Time) || raise Authly::Error.access_denied
            expires = {paid_until, Time.utc + 1.hour}.min
            purpose = "deployments/#{client_id}"
            claims = {"kind" => "human", "purpose" => purpose} of String => Authly::AdditionalClaim
            Authly::IssuanceOptions.new(audience(purpose), expires, claims)
          else
            raise Authly::Error.unsupported_grant_type
          end
        end
      )
      @@current = self
    end

    def begin_issuance! : Nil
      configure_authly! unless @@current.same?(self)
      raise Authly::VerificationUnavailable.new("New credential issuance is not enabled") unless settings.issue?
    end

    def audience(purpose : String) : String
      "#{settings.issuer}/#{purpose}"
    end

    def issue(client : String, subject : String, scope : String, purpose : String, expires : Time, claims = {} of String => Authly::AdditionalClaim) : String
      begin_issuance!
      options = Authly::IssuanceOptions.new(audience(purpose), expires, claims.merge({"purpose" => purpose} of String => Authly::AdditionalClaim))
      token = Authly::AccessToken.new(client, scope, subject: subject, options: options)
      payload = Authly.jwt_decode(token.access_token)[0].as_h
      @store.store(token.jti, payload)
      token.access_token
    end

    # Implements `Authly::TokenVerifier` for `Azu::Auth::AuthlyAuthenticator`.
    def verify(token : String) : Authly::Claims
      raise Authly::Error.invalid_token if token.bytesize > 8192
      if claims = verify(token, "api") || verify(token, "metrics")
        return claims
      end
      raise Authly::Error.invalid_token
    end

    def verify(token : String, purpose : String) : Authly::Claims?
      return nil if token.bytesize > 8192
      configure_authly! unless @@current.same?(self)
      claims = Authly::StrategyTokenVerifier.new(audience: audience(purpose)).verify(token)
      claims if claims && claims["purpose"]?.try(&.as_s?) == purpose
    end

    def machine(token : String, purpose : String) : {Authly::Claims, Client}?
      claims = verify(token, purpose) || return nil
      return nil unless claims["kind"]?.try(&.as_s?) == "machine"
      client = @clients.find(claims.client_id.to_s) || return nil
      return nil unless claims["client_revision"]?.try(&.as_i64?) == client.revision
      if org = client.organization_id
        return nil unless @db.query_one?("SELECT true FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND a.active=true AND a.email_verified=true", org, client.account_id, as: Bool)
        if env = client.environment_id
          return nil unless @db.query_one?("SELECT true FROM environments WHERE id=$1 AND organization_id=$2 AND status<>'disabled'", env, org, as: Bool)
        end
      end
      return nil unless claims.subject == client.id.to_s
      return nil unless claims.scopes.all? { |scope| client.scopes.split.includes?(scope) }
      {claims, client}
    end

    def exchange_deployment_code(client_id : String, client_secret : String, code : String, verifier : String, redirect_uri : String) : String
      dep = @clients.deployment(client_id) || raise Authly::Error.unauthorized_client
      target_id = UUID.new(client_id)
      org_id = dep[2]
      callback = "#{dep[1]}/api/v1/saas/callback"
      raise Authly::Error.invalid_grant unless code.bytesize <= 4096 && code.count('.') == 2 && /\A[A-Za-z0-9._~-]{43,128}\z/.matches?(verifier) && redirect_uri == callback
      raise Authly::Error.access_denied unless eligible_org?(org_id)
      begin_issuance!
      issued_json = ""
      @db.transaction do |tx|
        c = tx.connection
        row = c.query_one?("DELETE FROM licensed_oauth_codes WHERE code_hash=$1 AND deployment_id=$2 AND organization_id=$3 AND expires_at>now() RETURNING account_id,browser_hash,challenge", sha(code), target_id, org_id, as: {Int64, String, String}) || raise Authly::Error.invalid_grant
        challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
        raise Authly::Error.invalid_grant unless Crypto::Subtle.constant_time_compare(row[2], challenge)
        raise Authly::Error.invalid_grant unless deployment_session_valid?(row[1], row[0], org_id)
        expires = c.query_one("SELECT LEAST(b.expires_at,ba.paid_until,now()+interval '1 hour',COALESCE(s.expires_at,t.expires_at,b.expires_at)) FROM control_browser_sessions b JOIN billing_accounts ba ON ba.organization_id=$2 LEFT JOIN control_sessions s ON s.token_hash=b.source_token_hash LEFT JOIN control_tokens t ON t.token_hash=b.source_token_hash WHERE b.token_hash=$1", row[1], org_id, as: Time)
        purpose = "deployments/#{target_id}"
        options = Authly::IssuanceOptions.new(audience(purpose), expires, {"kind" => "human", "session_hash" => row[1], "purpose" => purpose} of String => Authly::AdditionalClaim)
        issued = if client_secret.empty?
                   decoded = Authly.jwt_decode(code).first
                   raise Authly::Error.invalid_grant unless decoded["client_id"]?.try(&.as_s?) == client_id && decoded["token_type"]?.try(&.as_s?) == "authorization_code" && decoded["redirect_uri"]?.try(&.as_s?) == redirect_uri
                   raise Authly::Error.invalid_grant unless @store.consume(decoded["jti"].as_s)
                   scope_str = decoded["scope"].as_s
                   user_id = decoded["user_id"].as_s
                   id_tok = if scope_str.split.includes?("openid")
                              id_payload = Authly.owners.id_token(user_id)
                              nonce_val = decoded["nonce"]?.try(&.as_s?).to_s
                              id_payload["nonce"] = nonce_val unless nonce_val.empty?
                              id_payload["iss"] = Authly.config.issuer
                              id_payload["aud"] = client_id
                              Authly.jwt_encode(id_payload)
                            end
                   Authly::AccessToken.new(client_id, scope_str, id_tok, subject: user_id, options: options)
                 else
                   Authly.access_token("authorization_code", client_id: client_id, client_secret: client_secret, code: code, verifier: verifier, redirect_uri: redirect_uri, options: options)
                 end
        payload = Authly.jwt_decode(issued.access_token)[0].as_h
        raise Authly::Error.invalid_grant unless payload["sub"].as_s == "account:#{row[0]}"
        @store.store(issued.jti, payload)
        c.exec("INSERT INTO licensed_access_tokens(token_hash,organization_id,deployment_id,account_id,browser_hash,expires_at) VALUES($1,$2,$3,$4,$5,$6)", sha(issued.access_token), org_id, target_id, row[0], row[1], expires)
        issued_json = issued.to_json
      end
      issued_json
    end

    def introspect_token(client_id : String, token : String) : String
      if client = @clients.find(client_id)
        purpose = client.organization_id ? "api" : "metrics"
        if pair = machine(token, purpose)
          claims, owner = pair
          if owner.id == client.id
            return {active: true, scope: claims.scopes.join(' '), cid: client_id, sub: claims.subject, exp: claims["exp"].as_i64}.to_json
          end
        end
        return {active: false}.to_json
      elsif dep = @clients.deployment(client_id)
        target_id = UUID.new(client_id)
        org_id = dep[2]
        eligible = eligible_org?(org_id)
        if eligible && (claims = verify(token, "deployments/#{target_id}")) && claims.client_id == client_id && claims["kind"]?.try(&.as_s?) == "human"
          row = @db.query_one?("SELECT t.account_id,t.browser_hash,a.username,m.role,LEAST(t.expires_at,ba.paid_until,bs.expires_at) FROM licensed_access_tokens t JOIN billing_accounts ba ON ba.organization_id=t.organization_id JOIN control_browser_sessions bs ON bs.token_hash=t.browser_hash JOIN accounts a ON a.id=t.account_id JOIN organization_memberships m ON m.account_id=t.account_id AND m.organization_id=t.organization_id WHERE t.token_hash=$1 AND t.deployment_id=$2 AND t.organization_id=$3 AND t.revoked_at IS NULL AND t.expires_at>now() AND a.active=true", sha(token), target_id, org_id, as: {Int64, String, String, String, Time})
          if row && deployment_session_valid?(row[1], row[0], org_id)
            identity = {id: row[0].to_s, subject: row[0].to_s, organization_id: org_id, deployment_id: target_id, name: row[2], role: row[3], expires_at: row[4].to_unix}
            return {active: true, scope: claims.scopes.join(' '), cid: client_id, sub: claims.subject, exp: row[4].to_unix, identity: identity}.to_json
          end
        end
        return {active: false, reason: eligible ? "session_revoked" : "paid_license_required"}.to_json
      end
      {active: false}.to_json
    end

    def userinfo_response(auth_header : String) : {Int32, String}
      unless auth_header.starts_with?("Bearer ")
        return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json}
      end
      token = auth_header.lchop("Bearer ")
      return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json} if token.bytesize > 4096
      decoded = begin
        Authly.jwt_decode(token)[0]
      rescue
        return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json}
      end
      id = decoded["cid"]?.try(&.as_s?)
      return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json} unless id
      claims = verify(token, "deployments/#{id}")
      return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json} unless claims
      return {403, {error: {code: "insufficient_scope", message: "Insufficient scope"}}.to_json} unless claims.scope?("openid")
      dep = @clients.deployment(id)
      return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json} unless dep
      target_id = UUID.new(id)
      org_id = dep[2]
      return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json} unless eligible_org?(org_id)
      row = @db.query_one?("SELECT t.account_id,t.browser_hash,a.username,a.email,a.email_verified FROM licensed_access_tokens t JOIN billing_accounts ba ON ba.organization_id=t.organization_id JOIN control_browser_sessions bs ON bs.token_hash=t.browser_hash JOIN accounts a ON a.id=t.account_id JOIN organization_memberships m ON m.account_id=t.account_id AND m.organization_id=t.organization_id WHERE t.token_hash=$1 AND t.deployment_id=$2 AND t.organization_id=$3 AND t.revoked_at IS NULL AND t.expires_at>now() AND a.active=true", sha(token), target_id, org_id, as: {Int64, String, String, String, Bool})
      return {401, {error: {code: "unauthenticated", message: "Authentication required"}}.to_json} unless row && deployment_session_valid?(row[1], row[0], org_id)
      info = {"sub" => JSON::Any.new("account:#{row[0]}")}
      info["name"] = JSON::Any.new(row[2]) if claims.scope?("profile")
      if claims.scope?("email")
        info["email"] = JSON::Any.new(row[3])
        info["email_verified"] = JSON::Any.new(row[4])
      end
      {200, info.to_json}
    end

    def revoke_token(client_id : String, token : String) : Nil
      if @clients.find(client_id)
        Authly.revoke(token) if Authly::TokenManager.instance.issued_to?(token, client_id)
      elsif dep = @clients.deployment(client_id)
        target_id = UUID.new(client_id)
        @db.exec("UPDATE licensed_access_tokens SET revoked_at=now() WHERE token_hash=$1 AND deployment_id=$2 AND organization_id=$3", sha(token), target_id, dep[2])
        Authly.revoke(token) if token.includes?('.') && Authly::TokenManager.instance.issued_to?(token, client_id)
      end
    end

    def deployment_session_valid?(hash : String, account : Int64, org : UUID) : Bool
      if Runtime.mfa_required?(@db, account)
        return false unless @db.query_one?("SELECT true FROM accounts WHERE id=$1 AND mfa_enabled=true", account, as: Bool)
      end
      @db.query_one("SELECT #{SESSION_VALID} AND EXISTS(SELECT 1 FROM accounts a JOIN organization_memberships m ON m.account_id=a.id WHERE a.id=$2 AND a.active=true AND a.email_verified=true AND m.organization_id=$3)", hash, account, org, as: Bool)
    end

    private def eligible_org?(org : UUID) : Bool
      if refresh = @billing_refresh
        begin
          return refresh.call(org)
        rescue ex : JoobQUI::Licensing::Failure
          # Stripe did not answer (or the billing client is busy): judge by what the ledger last recorded, as a
          # server's check-in does, instead of signing every member of a paying organization out.
          raise ex unless ex.http_status >= 500
          return @db.query_one?("SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false", org, as: Bool) == true
        end
      end
      @db.query_one?("SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until>now() AND financial_hold=false AND (manual_override=true OR verified_at>now()-interval '90 seconds')", org, as: Bool) == true
    end

    private def sha(value : String) : String
      Digest::SHA256.hexdigest(value)
    end
  end
end
