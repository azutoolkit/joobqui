require "../services/api/role"
require "../services/api/audit"
require "../services/api/notifications/egress"
require "../services/api/sso/protocol"
require "./password_login"

module JoobQUI::ControlPlane
  # Providers are explicitly attached to a tenant. Email domains never select
  # an organization or establish membership.
  class IdentityFederation
    alias Sso = Api::Sso
    record Provider, config : Sso::Config, remote : Sso::Provider, egress : Api::Notifications::Egress
    @providers = {} of UUID => Provider

    def initialize(@db : DB::Database, @identity : Identity::Runtime, @limits : RateLimiter, @login : PasswordLogin, @mfa : IdentityMfa, env = ENV)
      path = env["JOOBQUI_SSO_PROVIDERS_FILE"]?
      return unless path
      JSON.parse(File.read(path)).as_a.each do |entry|
        org = UUID.new(entry["organization_id"].as_s)
        raise ArgumentError.new("Duplicate SSO organization") if @providers.has_key?(org)
        config = Sso::Config.new(entry["issuer"].as_s, entry["client_id"].as_s, File.read(entry["client_secret_file"].as_s).strip, @identity.settings.issuer,
          role_map: Sso::RoleMap.parse(entry["role_map"]?.try(&.as_s?)), auto_create: entry["auto_provision"]?.try(&.as_bool?) == true,
          link_by_email: entry["link_by_email"]?.try(&.as_bool?) == true, name: entry["name"]?.try(&.as_s?) || "Single sign-on", callback_path: "/auth/oidc/callback").validate!
        egress = Api::Notifications::Egress.new(allow_private: false)
        @providers[org] = Provider.new(config, Sso::Provider.new(config, egress), egress)
      end
    end

    def enabled? : Bool
      !@providers.empty?
    end

    def call(context : HTTP::Server::Context) : Nil
      raise ApiFailure.new(405, "method_not_allowed") unless context.request.method == "GET"
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Referrer-Policy"] = "no-referrer"
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("sso:#{Digest::SHA256.hexdigest(peer)}", 30, 300)
      params = context.request.query_params
      if context.request.path == "/auth/oidc/start"
        org = UUID.new(params["organization_id"])
        provider = @providers[org]? || raise ApiFailure.new(404, "sso_not_configured")
        config = provider.config
        metadata = provider.remote.metadata
        state, nonce, verifier, binding = Random::Secure.hex(32), Random::Secure.hex(32), Random::Secure.urlsafe_base64(48), Random::Secure.hex(32)
        continuation = params["continue"]?.to_s
        continuation = "/ui/" unless continuation.bytesize <= 4096 && (continuation == "/ui/" || continuation.starts_with?("/ui/authorize?")) && !continuation.includes?('\r') && !continuation.includes?('\n') && !continuation.includes?('\\')
        payload = {return_to: continuation, purpose: "sso", organization_id: org.to_s, nonce: nonce, verifier: verifier, binding: Digest::SHA256.hexdigest(binding)}
        @db.exec("INSERT INTO authly_states(key_hash,payload,expires_at) VALUES($1,$2::jsonb,now()+interval '5 minutes')", Digest::SHA256.hexdigest(state), payload.to_json)
        context.response.cookies << HTTP::Cookie.new("joobqui.oidc", binding, path: "/auth/oidc", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, max_age: 5.minutes)
        query = URI::Params{"response_type" => "code", "client_id" => config.client_id, "redirect_uri" => config.redirect_uri, "scope" => config.scopes, "state" => state, "nonce" => nonce, "code_challenge" => Sso::Jose.encode(Digest::SHA256.digest(verifier)), "code_challenge_method" => "S256"}
        redirect(context, "#{metadata.authorization_endpoint}#{metadata.authorization_endpoint.includes?('?') ? '&' : '?'}#{query}")
      else
        state = params["state"]?.to_s
        raise ApiFailure.new(401, "sso_state_invalid") unless /\A[0-9a-f]{64}\z/.matches?(state)
        text = @db.query_one?("DELETE FROM authly_states WHERE key_hash=$1 AND expires_at>now() AND payload->>'purpose'='sso' RETURNING payload::text", Digest::SHA256.hexdigest(state), as: String) || raise ApiFailure.new(401, "sso_state_invalid")
        stored = JSON.parse(text)
        binding = context.request.cookies["joobqui.oidc"]?.try(&.value).to_s
        context.response.cookies << HTTP::Cookie.new("joobqui.oidc", "", path: "/auth/oidc", secure: true, http_only: true, max_age: 0.seconds)
        raise ApiFailure.new(401, "sso_state_invalid") unless Crypto::Subtle.constant_time_compare(stored["binding"].as_s, Digest::SHA256.hexdigest(binding)) && !params.has_key?("error")
        org = UUID.new(stored["organization_id"].as_s)
        provider = @providers[org]? || raise ApiFailure.new(401, "sso_not_configured")
        external = Sso::Protocol.new(provider.config, provider.remote, provider.egress).identity(params["code"], stored["verifier"].as_s, stored["nonce"].as_s)
        account = resolve(org, provider.config, external)
        if @db.query_one("SELECT mfa_enabled FROM accounts WHERE id=$1", account, as: Bool)
          challenge = @mfa.challenge(account, org.to_s)
          context.response.cookies << HTTP::Cookie.new("joobqui.mfa_challenge", challenge, path: "/auth/login/mfa", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 5.minutes)
          destination = URI.parse(stored["return_to"].as_s)
          query = destination.query_params
          query["mfa"] = "required"
          destination.query = query.to_s
          redirect(context, destination.to_s)
        else
          cookie, _ = @login.finish(account, org.to_s)
          context.response.cookies << HTTP::Cookie.new("joobqui.control_session", cookie, path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
          redirect(context, stored["return_to"].as_s)
        end
      end
    rescue Sso::Refusal
      raise ApiFailure.new(401, "sso_identity_rejected")
    rescue Sso::Unavailable
      raise ApiFailure.new(503, "sso_unavailable")
    rescue ArgumentError | KeyError | TypeCastError
      raise ApiFailure.new(422, "invalid_sso_request")
    end

    def resolve(org : UUID, config : Sso::Config, external : Sso::Identity) : Int64
      mapped = external.groups.try { |groups| config.role_map.role_for(groups) }
      raise ApiFailure.new(403, "sso_groups_unmapped") if external.groups && !mapped
      @db.transaction do |tx|
        c = tx.connection
        c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", org, as: UUID)
        c.exec("SELECT pg_advisory_xact_lock($1)", CLI::ACCOUNT_PROVISIONING_LOCK)
        account = c.query_one?("SELECT account_id FROM authly_external_identities WHERE issuer=$1 AND subject=$2", config.issuer, external.subject, as: Int64)
        unless account
          existing = c.query_one?("SELECT id,email_verified,active FROM accounts WHERE lower(email)=$1", external.email, as: {Int64, Bool, Bool})
          if existing
            raise ApiFailure.new(403, "sso_link_required") unless config.link_by_email? && existing[1] && existing[2]
            # Linking cannot add membership to an existing shared account unless
            # provisioning was explicitly enabled for this organization.
            account = existing[0]
          else
            raise ApiFailure.new(403, "sso_provisioning_disabled") unless config.auto_create?
            account = c.query_one("INSERT INTO accounts(email,username,password_hash,active,email_verified) VALUES($1,$2,$3,true,true) RETURNING id", external.email, external.name || external.email, Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s, as: Int64)
          end
          c.exec("INSERT INTO authly_external_identities(id,account_id,issuer,subject) VALUES($1,$2,$3,$4)", UUID.random, account, config.issuer, external.subject)
        end
        raise ApiFailure.new(403, "account_inactive") unless c.query_one?("SELECT true FROM accounts WHERE id=$1 AND active=true AND email_verified=true", account, as: Bool)
        member = c.query_one?("SELECT role,role_locked FROM organization_memberships WHERE account_id=$1 AND organization_id=$2", account, org, as: {String, Bool})
        if member
          if mapped && !member[1] && member[0] != mapped.wire
            if member[0] == "admin" && !mapped.admin?
              count = c.query_one("SELECT count(*) FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.role='admin' AND a.active=true", org, as: Int64)
              raise ApiFailure.new(409, "last_admin") if count <= 1
            end
            c.exec("UPDATE organization_memberships SET role=$3 WHERE organization_id=$1 AND account_id=$2", org, account, mapped.wire)
          end
        else
          role = mapped || config.role_map.fallback
          raise ApiFailure.new(403, "sso_membership_required") unless config.auto_create? && role
          c.exec("INSERT INTO organization_memberships(organization_id,account_id,role,role_locked) VALUES($1,$2,$3,false)", org, account, role.wire)
        end
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES($1,$2,'sso.login','success')", org, "account:#{account}")
        account.not_nil!
      end.not_nil!
    end

    private def redirect(context, url)
      context.response.status_code = 303
      context.response.headers["Location"] = url
    end
  end
end
