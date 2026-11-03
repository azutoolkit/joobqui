require "./settings"
require "./clients"
require "./policy"

module JoobQUI::Identity
  enum Kind
    Human
    Machine
    InternalService
  end

  record Subject, kind : Kind, id : String, account_id : Int64? = nil, client_id : UUID? = nil, session_id : String? = nil

  class Runtime
    getter settings : Settings
    getter clients : Clients
    getter store : TokenStore

    def initialize(@db : DB::Database, @settings : Settings)
      @store = TokenStore.new(@db)
      @clients = Clients.new(@db)
      settings.configure(Authly.config)
      Authly.config.token_store = @store
      Authly.config.state_store = StateStore.new(@db)
      Authly.config.clients = @clients
      Authly.config.owners = Owners.new(@db)
      @db.exec("INSERT INTO authly_migration(id) VALUES(1) ON CONFLICT(id) DO NOTHING")
      if settings.mode == "authly"
        ready = @db.query_one("SELECT issuance_started_at IS NOT NULL AND issuance_started_at<=now()-interval '30 days' AND COALESCE(legacy_last_used_at,issuance_started_at)<=now()-interval '7 days' FROM authly_migration WHERE id=1", as: Bool)
        raise ArgumentError.new("Authly retirement requires 30 days of transition and seven days without legacy use") unless ready
        raise ArgumentError.new("Upgrade all licensed deployments before retiring legacy authentication") if @db.query_one("SELECT EXISTS(SELECT 1 FROM licensed_deployments WHERE disabled_at IS NULL AND auth_protocol='legacy')", as: Bool)
        raise ArgumentError.new("Migrate or revoke all live legacy automation credentials before retirement") if @db.query_one("SELECT EXISTS(SELECT 1 FROM control_tokens WHERE revoked_at IS NULL AND (expires_at IS NULL OR expires_at>now()))", as: Bool)
        @db.exec("UPDATE authly_migration SET retired_at=COALESCE(retired_at,now()) WHERE id=1")
      end
    end

    def begin_issuance! : Nil
      raise Authly::VerificationUnavailable.new("New credential issuance is not enabled") unless settings.issue?
      @db.exec("UPDATE authly_migration SET issuance_started_at=COALESCE(issuance_started_at,now()) WHERE id=1 AND issuance_started_at IS NULL")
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

    def verify(token : String, purpose : String) : Authly::Claims?
      return nil if token.bytesize > 8192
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

    def machine_token(id : String, secret : String, scope : String) : String
      scope = scope.split.uniq.sort.join(' ')
      raise Authly::Error.unauthorized_client unless clients.authorized?(id, secret)
      raise Authly::Error.invalid_scope unless clients.allowed_scopes?(id, scope)
      client = clients.find(id) || raise Authly::Error.unauthorized_client
      if org = client.organization_id
        raise Authly::Error.unauthorized_client unless @db.query_one?("SELECT true FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND a.active=true AND a.email_verified=true", org, client.account_id, as: Bool)
      end
      begin_issuance!
      claims = {"kind" => "machine", "client_revision" => client.revision} of String => Authly::AdditionalClaim
      purpose = client.organization_id ? "api" : "metrics"
      options = Authly::IssuanceOptions.new(audience(purpose), Time.utc + 5.minutes, claims.merge({"purpose" => purpose} of String => Authly::AdditionalClaim))
      token = Authly.access_token("client_credentials", client_id: id, client_secret: secret, scope: scope, options: options)
      # Authly's client-credentials subject is the registered client identifier.
      # Keep that standard subject; the adapter checks it against cid below.
      @store.store(token.jti, Authly.jwt_decode(token.access_token)[0].as_h)
      token.to_json
    end

    def legacy! : Bool
      return false unless settings.mode == "dual"
      allowed = @db.query_one("SELECT retired_at IS NULL FROM authly_migration WHERE id=1", as: Bool)
      return false unless allowed
      @db.exec("UPDATE authly_migration SET legacy_last_used_at=now() WHERE id=1")
      true
    end
  end
end
