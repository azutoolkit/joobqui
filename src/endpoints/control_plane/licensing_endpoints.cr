module JoobQUI::ControlPlane
  module LicensingEndpointAction
    # Whether plans can be bought now (`Licensing::CheckoutMode`); the checkout and status endpoints override it.
    private def checkout_open? : Bool
      true
    end

    # The Stripe custom domain, told to the console in the status (`JOOBQUI_STRIPE_HOSTED_DOMAIN`); the status endpoint overrides it.
    private def billing_domain : String?
      nil
    end

    private def execute_licensing(
      ledger : JoobQUI::Licensing::LicenseStore?,
      billing : JoobQUI::Licensing::Billing?,
      limiter : RateLimiter?,
      action : String,
      signature : JoobQUI::Licensing::StripeSignature? = nil,
    ) : JsonResponse
      header "Cache-Control", "no-store"
      header "Pragma", "no-cache"
      ledger = ledger.not_nil!
      limiter = limiter.not_nil!
      if action == "webhook"
        raise ApiFailure.new(503, "billing_not_configured") unless billing
        text = bounded_body(65536)
        event = signature.not_nil!.verify(text, header["Stripe-Signature"]?.to_s)
        billing.event(event)
        return JsonResponse.empty
      end
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      actor = ControlPlane.licensing_actor(user)
      raise ApiFailure.new(429, "rate_limited") unless limiter.allow?("license:account:#{actor.organization_id}:#{actor.account_id}", 30)
      raw_json = @params.try(&.json) || context.request.body.try(&.gets_to_end) || "{}"
      body = method.get? ? JSON.parse("{}") : JSON.parse(raw_json.empty? ? "{}" : raw_json)
      LicensingRequest.validate_empty!(body) if action.in?("portal", "disable", "rotate")
      case action
      when "status"
        active = billing ? billing.refresh(actor.organization_id) : ledger.eligible?(actor.organization_id)
        deployments = ledger.deployments(actor.organization_id).map do |d|
          Views::LicensingDeploymentSummary.new(
            id: d.id,
            origin: d.origin,
            disabled: d.disabled,
            name: d.name,
            last_heartbeat_at: d.last_heartbeat_at,
            reported_users: d.reported_users,
            reported_version: d.reported_version,
            anomaly_flags: d.anomaly_flags,
            signed_checkins: d.signed_checkins,
          )
        end
        billing_row = ledger.is_a?(JoobQUI::Licensing::Ledger) ? ledger.as(JoobQUI::Licensing::Ledger).db.query_one?(
          "SELECT tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, pro_key_ttl_days, max_instances, trial_until, pro_trial_issued_at IS NOT NULL FROM billing_accounts WHERE organization_id=$1",
          actor.organization_id,
          as: {String, Int32, Int32, Bool, Bool, Time?, Int32?, Int32?, Time?, Bool}
        ) : nil
        on_trial = ledger.trial?(actor.organization_id)
        trial_until = billing_row && on_trial ? billing_row[8] : nil
        trial_used = billing_row ? billing_row[9] : false
        tier = billing_row ? billing_row[0] : "pro"
        max_users = billing_row ? billing_row[1] : 0
        max_deployments = billing_row ? billing_row[2] : 1
        sso_allowed = billing_row ? billing_row[3] : false
        manual_override = billing_row ? billing_row[4] : false
        paid_until = billing_row ? billing_row[5] : nil
        pro_key_ttl_days = billing_row ? billing_row[6] : nil
        max_instances = (billing_row ? billing_row[7] : nil) || (JoobQUI::Licensing::Tier.parse?(tier).try(&.default_max_instances) || 0)

        # Pro key preview: what the next renewal would issue for this organisation. The portal never stores the
        # minted Pro token (it is stateless and distributed to deployments); this previews its type and expiry.
        pro_key_type = "none"
        pro_key_expires_at = nil.as(Time?)
        if active && ledger.is_a?(JoobQUI::Licensing::Ledger)
          led = ledger.as(JoobQUI::Licensing::Ledger)
          if led.pro_issuer && (ends = trial_until)
            # A trial's key is renewed a day at a time until the trial ends, with no grace after it.
            pro_key_expires_at = ends
            pro_key_type = "trial"
          elsif led.pro_issuer && (pu = paid_until)
            effective_ttl = pro_key_ttl_days || led.pro_ttl_default
            now = Time.utc
            pro_key_expires_at = {now + effective_ttl.days, pu + led.grace_days.days}.min
            pro_key_type = "paid"
          end
        end

        JsonResponse.new(
          Views::LicensingStatus.new(
            eligible: active,
            status: ledger.status(actor.organization_id),
            deployments: deployments,
            tier: tier,
            max_users: max_users,
            max_deployments: max_deployments,
            sso_allowed: sso_allowed,
            manual_override: manual_override,
            paid_until: paid_until,
            self_serve_tiers: billing && checkout_open? ? billing.tiers : [] of String,
            self_serve_plans: billing && checkout_open? ? billing.plans : [] of String,
            checkout_open: checkout_open?,
            billing_domain: billing_domain,
            billing_portal: !billing.nil? && !ledger.customer(actor.organization_id).nil?,
            pro_key_ttl_days: pro_key_ttl_days,
            pro_key_type: pro_key_type,
            pro_key_expires_at: pro_key_expires_at,
            max_instances: max_instances,
            trial_until: trial_until,
            trial_used: trial_used,
          )
        )
      when "checkout"
        raise ApiFailure.new(503, "billing_not_configured") unless billing
        tier = body["tier"]?.try(&.as_s?) || "pro"
        JsonResponse.new(Views::LicensingUrl.new(url: billing.checkout(actor, header["Idempotency-Key"]?.to_s, tier: tier, interval: body["billing"]?.try(&.as_s?))))
      when "portal"
        raise ApiFailure.new(503, "billing_not_configured") unless billing
        JsonResponse.new(Views::LicensingUrl.new(url: billing.portal(actor)))
      when "register"
        billing.try(&.refresh(actor.organization_id))
        reg_req = LicensingRegisterDeploymentRequest.from_payload(body)
        deployment, secret, smart_token = ledger.register(actor, reg_req.origin, reg_req.name)
        JsonResponse.new(
          Views::LicensingRegistered.new(
            deployment_id: deployment.id,
            organization_id: deployment.organization_id,
            client_secret: secret,
            callback_uri: deployment.callback,
            license_key: smart_token,
          ),
          status: 201,
        )
      when "rotate"
        raw_id = params.path["id"]? || context.request.path.split('/')[-2]
        deployment, new_secret, smart_token = ledger.rotate_secret(actor, UUID.new(raw_id))
        JsonResponse.new(
          Views::LicensingRegistered.new(
            deployment_id: deployment.id,
            organization_id: deployment.organization_id,
            client_secret: new_secret,
            callback_uri: deployment.callback,
            license_key: smart_token,
          )
        )
      when "disable"
        raw_id = params.path["id"]? || context.request.path.split('/')[-2]
        ledger.disable(actor, UUID.new(raw_id))
        JsonResponse.empty
      when "authorization"
        id = UUID.new(params.query["client_id"]?.to_s)
        target = ledger.deployment(actor, id)
        active = billing ? billing.refresh(actor.organization_id) : ledger.eligible?(actor.organization_id)
        JsonResponse.new(Views::LicensingAuthorization.new(deployment_id: target.id, origin: target.origin, callback_uri: target.callback, eligible: active))
      when "authorize"
        auth_req = LicensingAuthorizeRequest.from_payload(body)
        billing.try(&.refresh(actor.organization_id))
        browser = cookies[JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE]?.try(&.value) || raise ApiFailure.new(401, "browser_session_required")
        url = ledger.authorize_oidc(actor, auth_req.client_uuid, browser, auth_req.challenge, auth_req.state, auth_req.redirect_uri, auth_req.resolved_scope, auth_req.resolved_nonce)
        JsonResponse.new(Views::LicensingRedirect.new(redirect_uri: url))
      else
        raise ApiFailure.new(404, "not_found")
      end
    rescue ex : JoobQUI::Licensing::Failure
      raise ApiFailure.new(ex.http_status, ex.code)
    rescue ex : ApiFailure
      raise ex
    rescue ex : ArgumentError | TypeCastError | KeyError | JSON::ParseException
      raise ApiFailure.new(422, "invalid_license_request")
    end

    # A deployment disabling itself with its own credentials (Basic deployment_id:secret).
    private def execute_self_disable(ledger : JoobQUI::Licensing::LicenseStore?, limiter : RateLimiter?) : JsonResponse
      header "Cache-Control", "no-store"
      led = ledger.as?(JoobQUI::Licensing::Ledger) || raise ApiFailure.new(503, "licensing_unavailable")
      auth = header["Authorization"]?.to_s
      raise ApiFailure.new(401, "unauthorized") unless auth.starts_with?("Basic ")
      parts = (Base64.decode_string(auth.lchop("Basic ").strip) rescue "").split(':', 2)
      raise ApiFailure.new(401, "unauthorized") unless parts.size == 2
      id = UUID.parse?(parts[0]) || raise ApiFailure.new(401, "unauthorized")
      limiter = limiter || raise ApiFailure.new(503, "licensing_unavailable")
      raise ApiFailure.new(429, "rate_limited") unless limiter.allow?("license:self_disable:#{id}:#{ClientAddress.of(context)}", 10)
      body = String.build { |io| context.request.body.try { |b| IO.copy(b, io, 4096) } }
      led.self_disable(id, parts[1], checkin_signature(body))
      JsonResponse.empty
    rescue ex : JoobQUI::Licensing::Failure
      raise ApiFailure.new(ex.http_status, ex.code)
    end

    private def execute_heartbeat(
      ledger : JoobQUI::Licensing::LicenseStore?,
      billing : JoobQUI::Licensing::Billing?,
      limiter : RateLimiter?,
    ) : JsonResponse
      header "Cache-Control", "no-store"
      header "Pragma", "no-cache"
      ledger = ledger.not_nil!
      limiter = limiter.not_nil!

      auth_header = header["Authorization"]? || raise ApiFailure.new(401, "unauthorized")
      raise ApiFailure.new(401, "unauthorized") unless auth_header.starts_with?("Basic ")

      raw = auth_header.lchop("Basic ").strip
      decoded = Base64.decode_string(raw) rescue raise ApiFailure.new(401, "unauthorized")
      parts = decoded.split(':', 2)
      raise ApiFailure.new(401, "unauthorized") unless parts.size == 2 && !parts[0].empty? && !parts[1].empty?

      deployment_id = UUID.new(parts[0]) rescue raise ApiFailure.new(401, "unauthorized")
      secret = parts[1]

      # Per deployment and caller: anyone can name a deployment id, so a bucket of the id alone would let a stranger
      # spend the deployment's own check-ins with wrong secrets (and, kept up past the grace, end its licence).
      raise ApiFailure.new(429, "rate_limited") unless limiter.allow?("license:heartbeat:#{deployment_id}:#{ClientAddress.of(context)}", 60)

      # Bound the heartbeat body: a deployment is authenticated but still untrusted, and the body now carries an
      # array (pro_features). Cap it at 64 KiB so a large payload cannot amplify memory/CPU.
      raw_json = @params.try(&.json)
      if raw_json
        raise ApiFailure.new(413, "request_too_large") if raw_json.bytesize > 65536
      else
        buffer = IO::Memory.new
        context.request.body.try { |io| IO.copy(io, buffer, 65537) }
        raise ApiFailure.new(413, "request_too_large") if buffer.size > 65536
        raw_json = buffer.to_s
      end
      body = JSON.parse(raw_json.empty? ? "{}" : raw_json)
      hb_req = LicensingHeartbeatRequest.from_payload(body)

      entitlement = ledger.heartbeat(
        deployment_id: deployment_id,
        secret: secret,
        origin: hb_req.origin,
        active_users: hb_req.active_users,
        version: hb_req.version,
        instance_id: hb_req.clean_instance_id,
        worker_count: hb_req.worker_count,
        pro_features: hb_req.clean_features,
        source_ip: ClientAddress.of(context),
        signature: checkin_signature(raw_json),
      )

      JsonResponse.new(Views::LicensingHeartbeat.new(entitlement))
    rescue ex : JoobQUI::Licensing::Failure
      raise ApiFailure.new(ex.http_status, ex.code)
    rescue ex : ApiFailure
      raise ex
    rescue ex : ArgumentError | TypeCastError | KeyError | JSON::ParseException
      raise ApiFailure.new(422, "invalid_license_request")
    end

    # The installation key's signature of this check-in, when the server sent one (see `Licensing::InstallationKey`).
    private def checkin_signature(body : String) : JoobQUI::Licensing::CheckinSignature?
      signature = header[JoobQUI::Licensing::InstallationKey::HEADER_SIGNATURE]?.try(&.strip) || return nil
      timestamp = header[JoobQUI::Licensing::InstallationKey::HEADER_TIMESTAMP]?.to_s.strip
      nonce = header[JoobQUI::Licensing::InstallationKey::HEADER_NONCE]?.to_s.strip
      JoobQUI::Licensing::CheckinSignature.new(timestamp, nonce, signature, context.request.path, body)
    end

    private def bounded_body(limit)
      raise ApiFailure.new(415, "unsupported_media_type") unless header["Content-Type"]?.to_s.split(';')[0] == "application/json"
      if pre = @params.try(&.json)
        raise ApiFailure.new(413, "request_too_large") if pre.bytesize > limit
        raise ApiFailure.new(422, "json_too_deep") if BoundedJSON.depth(pre) > 32
        return pre
      end
      text = IO::Memory.new
      context.request.body.try { |io| IO.copy(io, text, limit + 1) }
      raise ApiFailure.new(413, "request_too_large") if text.size > limit
      raise ApiFailure.new(422, "json_too_deep") if BoundedJSON.depth(text.to_s) > 32
      text.to_s
    end
  end

  class LicensingHTTP
    include Azu::Endpoint(Azu::Request, JsonResponse)
    include LicensingEndpointAction

    def initialize(
      @ledger : JoobQUI::Licensing::LicenseStore,
      @billing : JoobQUI::Licensing::Billing,
      @limiter : RateLimiter,
      @action : String,
      @signature : JoobQUI::Licensing::StripeSignature? = nil,
    ); end

    def call : JsonResponse
      execute_licensing(@ledger, @billing, @limiter, @action, @signature)
    end
  end

  struct LicensingSubscriptionEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::LicensingStatus))
    include LicensingEndpointAction

    get "/v1/licensing"
    require_role :viewer
    require_scopes "console:read"
    summary "Read licensing subscription status and registered self-hosted deployments"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?,
                   @checkout_open : Bool = true, @billing_domain : String? = nil)
    end

    private def checkout_open? : Bool
      @checkout_open
    end

    private def billing_domain : String?
      @billing_domain
    end

    def call : Json(Views::LicensingStatus)
      Json(Views::LicensingStatus).new(execute_licensing(@ledger, @billing, @limiter, "status"))
    end
  end

  struct LicensingCheckoutEndpoint
    include Azu::Endpoint(LicensingCheckoutRequest, Json(Views::LicensingUrl))
    include LicensingEndpointAction

    post "/v1/licensing/checkout"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Create a Stripe checkout session for self-hosted licensing"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?,
                   @checkout_open : Bool = true)
    end

    private def checkout_open? : Bool
      @checkout_open
    end

    def call : Json(Views::LicensingUrl)
      # Before launch (JOOBQUI_CHECKOUT_MODE=closed) nothing is sold: answered before Stripe is asked anything.
      raise ApiFailure.new(409, "checkout_not_open") unless checkout_open?
      Json(Views::LicensingUrl).new(execute_licensing(@ledger, @billing, @limiter, "checkout"))
    end
  end

  struct LicensingPortalEndpoint
    include Azu::Endpoint(LicensingRequest, Json(Views::LicensingUrl))
    include LicensingEndpointAction

    post "/v1/licensing/portal"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Create a Stripe billing portal session"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingUrl)
      Json(Views::LicensingUrl).new(execute_licensing(@ledger, @billing, @limiter, "portal"))
    end
  end

  struct LicensingRegisterDeploymentEndpoint
    include Azu::Endpoint(LicensingRegisterDeploymentRequest, Json(Views::LicensingRegistered))
    include LicensingEndpointAction

    post "/v1/licensing/deployments"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Register a licensed self-hosted deployment"
    success_status 201

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingRegistered)
      Json(Views::LicensingRegistered).new(execute_licensing(@ledger, @billing, @limiter, "register"))
    end
  end

  struct LicensingHeartbeatEndpoint
    include Azu::Endpoint(LicensingHeartbeatRequest, Json(Views::LicensingHeartbeat))
    include LicensingEndpointAction

    post "/v1/licensing/heartbeat"
    public!
    csrf_exempt!
    summary "Process self-hosted deployment heartbeat and issue renewed license token"
    description "Authenticates deployment via Basic Auth (deployment_id:secret), updates telemetry, and returns an Entitlement with a renewed smart token."

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingHeartbeat)
      Json(Views::LicensingHeartbeat).new(execute_heartbeat(@ledger, @billing, @limiter))
    end
  end

  struct LicensingRotateDeploymentEndpoint
    include Azu::Endpoint(LicensingRequest, Json(Views::LicensingRegistered))
    include LicensingEndpointAction

    post "/v1/licensing/deployments/:id/rotate"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Rotate the secret and issue a fresh smart token for a licensed deployment"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingRegistered)
      Json(Views::LicensingRegistered).new(execute_licensing(@ledger, @billing, @limiter, "rotate"))
    end
  end

  struct LicensingDisableDeploymentEndpoint
    include Azu::Endpoint(LicensingRequest, Json(Views::EmptyObject))
    include LicensingEndpointAction

    post "/v1/licensing/deployments/:id/disable"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Disable a licensed self-hosted deployment"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_licensing(@ledger, @billing, @limiter, "disable"))
    end
  end

  struct LicensingAuthorizationReadEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::LicensingAuthorization))
    include LicensingEndpointAction

    get "/v1/licensing/authorization"
    require_role :viewer
    require_scopes "console:read"
    summary "Inspect pending OIDC authorization details for a licensed deployment"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingAuthorization)
      Json(Views::LicensingAuthorization).new(execute_licensing(@ledger, @billing, @limiter, "authorization"))
    end
  end

  struct LicensingAuthorizeEndpoint
    include Azu::Endpoint(LicensingAuthorizeRequest, Json(Views::LicensingRedirect))
    include LicensingEndpointAction

    post "/v1/licensing/authorizations"
    require_role :viewer
    require_scopes "console:write"
    audit! critical: true
    summary "Approve OIDC authorization for a licensed self-hosted deployment"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingRedirect)
      Json(Views::LicensingRedirect).new(execute_licensing(@ledger, @billing, @limiter, "authorize"))
    end
  end

  struct LicensingSelfDisableEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))
    include LicensingEndpointAction

    post "/v1/licensing/self/disable"
    public!
    csrf_exempt!
    summary "Disable the calling deployment (its Disconnect), authenticated by its own credentials"
    description "Authenticates via Basic Auth (deployment_id:secret)."

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @limiter : RateLimiter?)
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_self_disable(@ledger, @limiter))
    end
  end

  struct LicensingStripeWebhookEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))
    include LicensingEndpointAction

    post "/billing/stripe/webhook"
    public!
    csrf_exempt!
    summary "Receive and verify Stripe billing webhook events"

    def initialize(
      @ledger : JoobQUI::Licensing::LicenseStore?,
      @billing : JoobQUI::Licensing::Billing?,
      @limiter : RateLimiter?,
      @signature : JoobQUI::Licensing::StripeSignature?,
    )
    end

    def call : Json(Views::EmptyObject)
      Json(Views::EmptyObject).new(execute_licensing(@ledger, @billing, @limiter, "webhook", @signature))
    end
  end

  # The OAuth back channel's rate limits (`Identity::OAuthLimits`): an authenticated call counts against its client id
  # only (so callers sharing a proxy's address never 429 each other, and a stranger cannot spend a client's bucket),
  # a failed authentication against the caller's address only.
  def self.oauth_allowed?(limiter : RateLimiter, context : HTTP::Server::Context, flow : String, client_id : String?) : Bool
    per_client, per_address = Identity::OAuthLimits::LIMITS[flow]
    if client = client_id
      limiter.allow?("oauth:#{flow}:client:#{Digest::SHA256.hexdigest(client)}", per_client)
    else
      limiter.allow?("oauth:#{flow}:failed:#{ClientAddress.of(context)}", per_address)
    end
  end

  # The licensing actor for *user*: `restricted` for an environment-scoped credential, `person` for a person signed in
  # themselves (not a machine client acting for them).
  def self.licensing_actor(user : Principal) : JoobQUI::Licensing::Actor
    JoobQUI::Licensing::Actor.new(user.organization_id, user.account_id, user.role.to_s.downcase, !user.environment_id.nil?, user.kind == "human")
  end

  # The connect flows: a self-hosted server asking for a device code and polling with it, an org admin approving or
  # denying the code on the portal, and enrollment tokens for unattended installs.
  module ConnectEndpointAction
    private def connect_ledger(ledger : JoobQUI::Licensing::LicenseStore?) : JoobQUI::Licensing::Ledger
      header "Cache-Control", "no-store"
      header "Pragma", "no-cache"
      ledger.as?(JoobQUI::Licensing::Ledger) || raise ApiFailure.new(503, "licensing_unavailable")
    end

    private def throttle!(limiter : RateLimiter?, bucket : String, limit : Int32) : Nil
      limiter = limiter || raise ApiFailure.new(503, "licensing_unavailable")
      raise ApiFailure.new(429, "rate_limited") unless limiter.allow?(bucket, limit)
    end

    # The org admin acting on the portal: a person, never an environment-scoped credential or machine client.
    private def connect_admin(limiter : RateLimiter?) : JoobQUI::Licensing::Actor
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      actor = ControlPlane.licensing_actor(user)
      throttle!(limiter, "license:account:#{actor.organization_id}:#{actor.account_id}", 30)
      actor
    end

    # Guessing user codes is throttled per account and, when the address is really the caller's, per address; a wrong
    # code costs the same as a right one.
    private def code_attempt!(limiter : RateLimiter?, actor : JoobQUI::Licensing::Actor) : Nil
      throttle!(limiter, "license:device:code:account:#{actor.account_id}", 10)
      throttle!(limiter, "license:device:code:address:#{ClientAddress.of(context)}", 30) if ClientAddress.trusted?(context)
    end

    # Runs a public connect call; a call that fails validation (an unknown token or device code, a malformed body) is
    # charged to the caller's address when that address is trusted, and to a global failure bucket, and is answered 429
    # once either is spent. Calls that pass are never charged there, so garbage from one proxy address cannot lock out
    # everyone behind it.
    private def failures_limited(limiter : RateLimiter?, name : String, per_address : Int32, global : Int32, codes : Array(String), & : -> T) : T forall T
      yield
    rescue ex : ApiFailure
      raise ex unless ex.code.in?(codes)
      limiter = limiter || raise ex
      within = limiter.allow?("license:#{name}:failed:global", global)
      within = limiter.allow?("license:#{name}:failed:#{ClientAddress.of(context)}", per_address) && within if ClientAddress.trusted?(context)
      raise ApiFailure.new(429, "rate_limited") unless within
      raise ex
    end

    BAD_INPUT = %w[invalid_connect_request https_origin_required invalid_installation_key]

    private def device_view(request : JoobQUI::Licensing::Ledger::DeviceRequest) : Views::LicensingDeviceRequest
      Views::LicensingDeviceRequest.new(request.user_code, request.origin, request.name, request.software_version, request.client_ip,
        request.expires_at, request.reconnect, request.reconnect_name, request.eligible, request.disabled)
    end

    private def token_view(token : JoobQUI::Licensing::Ledger::EnrollmentToken) : Views::LicensingEnrollmentTokenSummary
      Views::LicensingEnrollmentTokenSummary.new(token.id, token.name, token.hint, token.allowed_origin, token.max_uses, token.uses,
        token.expires_at, token.revoked, token.active?, token.created_at, token.last_used_at)
    end

    # Re-reads the organization's Stripe evidence before a public redemption (a token or an approved code is redeemed
    # long after an admin acted). Best effort: when Stripe cannot be reached the ledger's own rule decides.
    private def refresh_billing(billing : JoobQUI::Licensing::Billing?, org : UUID?) : Nil
      return unless billing && org
      billing.refresh(org)
    rescue ex
      ::Log.for("joobqui.licensing").warn { "billing_refresh_failed before a connect redemption (#{ex.class.name})" }
    end

    private def licensing_failure(& : -> T) : T forall T
      yield
    rescue ex : JoobQUI::Licensing::Failure
      raise ApiFailure.new(ex.http_status, ex.code)
    end
  end

  struct LicensingDeviceAuthorizeEndpoint
    include Azu::Endpoint(LicensingDeviceAuthorizeRequest, Json(Views::LicensingDeviceAuthorization))
    include ConnectEndpointAction

    post "/v1/licensing/device/authorize"
    public!
    csrf_exempt!
    summary "A self-hosted server asks to be connected: answers a device code (kept by the server) and a user code its admin approves"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingDeviceAuthorization)
      ledger = connect_ledger(@ledger)
      address = ClientAddress.of(context)
      trusted = ClientAddress.trusted?(context)
      grant = failures_limited(@limiter, "device:authorize", 30, 600, BAD_INPUT) do
        req = LicensingDeviceAuthorizeRequest.from_context(context, pre_read: @params.try(&.json))
        licensing_failure do
          JoobQUI::Licensing.origin(req.origin)
          if (key = req.public_key.presence) && JoobQUI::Licensing::InstallationKey.normalize_public_key(key).nil?
            raise JoobQUI::Licensing::Failure.new(422, "invalid_installation_key")
          end
        end
        # A valid request: per caller only when the address is really the caller's, and a global ceiling always.
        throttle!(@limiter, "license:device:authorize:#{address}", 10) if trusted
        throttle!(@limiter, "license:device:authorize:global", 600)
        licensing_failure { ledger.device_authorize(req.origin, req.name, req.software_version, req.public_key, address, trusted) }
      end
      uri = "#{ledger.identity_runtime.settings.issuer}/ui/connect"
      complete = "#{uri}?#{URI::Params{"user_code" => grant.user_code}}"
      Json(Views::LicensingDeviceAuthorization).new(Views::LicensingDeviceAuthorization.new(grant.device_code, grant.user_code, uri, complete, grant.expires_in, grant.interval))
    end
  end

  struct LicensingDeviceTokenEndpoint
    include Azu::Endpoint(LicensingDeviceTokenRequest, Json(Views::LicensingConnected))
    include ConnectEndpointAction

    post "/v1/licensing/device/token"
    public!
    csrf_exempt!
    summary "The server polls with its device code: authorization_pending, slow_down, access_denied, expired_token, or its licence once"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingConnected)
      ledger = connect_ledger(@ledger)
      throttle!(@limiter, "license:device:token:global", 12000)
      connection, organization = failures_limited(@limiter, "device:token", 120, 3000, BAD_INPUT + ["invalid_grant"]) do
        req = LicensingDeviceTokenRequest.from_context(context, pre_read: @params.try(&.json))
        refresh_billing(@billing, ledger.device_organization(req.device_code))
        licensing_failure { ledger.device_token(req.device_code) }
      end
      Json(Views::LicensingConnected).new(Views::LicensingConnected.new(connection.license_key, organization))
    end
  end

  struct LicensingDeviceReadEndpoint
    include Azu::Endpoint(LicensingDeviceDecisionRequest, Json(Views::LicensingDeviceRequest))
    include ConnectEndpointAction

    # POST, with the code in the body: a user code never lands in an access log or a browser history.
    post "/v1/licensing/device/lookup"
    require_role :admin
    require_scopes "console:read"
    summary "What a pending connect request declares, for the admin about to approve or deny its user code"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingDeviceRequest)
      ledger = connect_ledger(@ledger)
      actor = connect_admin(@limiter)
      code_attempt!(@limiter, actor)
      req = LicensingDeviceDecisionRequest.from_context(context, pre_read: @params.try(&.json))
      @billing.try(&.refresh(actor.organization_id))
      Json(Views::LicensingDeviceRequest).new(device_view(licensing_failure { ledger.device_lookup(actor, req.user_code) }))
    end
  end

  struct LicensingDeviceApproveEndpoint
    include Azu::Endpoint(LicensingDeviceDecisionRequest, Json(Views::LicensingDeviceRequest))
    include ConnectEndpointAction

    post "/v1/licensing/device/approve"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Approve a self-hosted server's user code: it connects to this organization when it next polls"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingDeviceRequest)
      ledger = connect_ledger(@ledger)
      actor = connect_admin(@limiter)
      code_attempt!(@limiter, actor)
      req = LicensingDeviceDecisionRequest.from_context(context, pre_read: @params.try(&.json))
      @billing.try(&.refresh(actor.organization_id))
      Json(Views::LicensingDeviceRequest).new(device_view(licensing_failure { ledger.device_decide(actor, req.user_code, true) }))
    end
  end

  struct LicensingDeviceDenyEndpoint
    include Azu::Endpoint(LicensingDeviceDecisionRequest, Json(Views::LicensingDeviceRequest))
    include ConnectEndpointAction

    post "/v1/licensing/device/deny"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Deny a self-hosted server's user code: its next poll answers access_denied"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingDeviceRequest)
      ledger = connect_ledger(@ledger)
      actor = connect_admin(@limiter)
      code_attempt!(@limiter, actor)
      req = LicensingDeviceDecisionRequest.from_context(context, pre_read: @params.try(&.json))
      Json(Views::LicensingDeviceRequest).new(device_view(licensing_failure { ledger.device_decide(actor, req.user_code, false) }))
    end
  end

  struct LicensingEnrollmentTokensEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::LicensingEnrollmentTokens))
    include ConnectEndpointAction

    get "/v1/licensing/enrollment-tokens"
    require_role :admin
    require_scopes "console:read"
    summary "List this organization's enrollment tokens (never the tokens themselves)"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingEnrollmentTokens)
      ledger = connect_ledger(@ledger)
      actor = connect_admin(@limiter)
      Json(Views::LicensingEnrollmentTokens).new(Views::LicensingEnrollmentTokens.new(licensing_failure { ledger.enrollment_tokens(actor) }.map { |token| token_view(token) }))
    end
  end

  struct LicensingEnrollmentTokenCreateEndpoint
    include Azu::Endpoint(LicensingEnrollmentTokenCreateRequest, Json(Views::LicensingEnrollmentTokenCreated))
    include ConnectEndpointAction

    post "/v1/licensing/enrollment-tokens"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Create an enrollment token for unattended installs (shown once; 24 hours and one use by default)"
    success_status 201

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingEnrollmentTokenCreated)
      ledger = connect_ledger(@ledger)
      actor = connect_admin(@limiter)
      req = LicensingEnrollmentTokenCreateRequest.from_context(context, pre_read: @params.try(&.json))
      @billing.try(&.refresh(actor.organization_id))
      created, token = licensing_failure { ledger.create_enrollment_token(actor, req.name, req.allowed_origin, req.expires_in_hours, req.max_uses) }
      Json(Views::LicensingEnrollmentTokenCreated).new(Views::LicensingEnrollmentTokenCreated.new(token, token_view(created)), status: 201)
    end
  end

  struct LicensingEnrollmentTokenRevokeEndpoint
    include Azu::Endpoint(LicensingRequest, Json(Views::EmptyObject))
    include ConnectEndpointAction

    post "/v1/licensing/enrollment-tokens/:id/revoke"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Revoke an enrollment token: servers can no longer connect with it"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::EmptyObject)
      ledger = connect_ledger(@ledger)
      actor = connect_admin(@limiter)
      id = UUID.parse?(params.path["id"]? || "") || raise ApiFailure.new(404, "enrollment_token_not_found")
      licensing_failure { ledger.revoke_enrollment_token(actor, id) }
      Json(Views::EmptyObject).empty
    end
  end

  struct LicensingTokenEnrollEndpoint
    include Azu::Endpoint(LicensingTokenEnrollRequest, Json(Views::LicensingConnected))
    include ConnectEndpointAction

    post "/v1/licensing/enroll"
    public!
    csrf_exempt!
    summary "A self-hosted server connects itself with an enrollment token and receives its licence"

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingConnected)
      ledger = connect_ledger(@ledger)
      address = ClientAddress.of(context)
      trusted = ClientAddress.trusted?(context)
      throttle!(@limiter, "license:enroll:global", 1200)
      connection, organization = failures_limited(@limiter, "enroll", 10, 300, BAD_INPUT + ["invalid_enrollment_token"]) do
        req = LicensingTokenEnrollRequest.from_context(context, pre_read: @params.try(&.json))
        refresh_billing(@billing, ledger.token_organization(req.token))
        licensing_failure { ledger.enroll_with_token(req.token, req.origin, req.name, req.public_key, trusted ? address : nil) }
      end
      Json(Views::LicensingConnected).new(Views::LicensingConnected.new(connection.license_key, organization))
    end
  end

  struct PlatformInstanceLimitEndpoint
    include Azu::Endpoint(PlatformInstanceLimitRequest, Json(Views::EmptyObject))

    patch "/v1/platform/organizations/:id/instance-limit"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Set a customer organization's soft limit of instances per licence, or null for the tier default (platform admin only)"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      user = ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      org_id = UUID.parse?(params.path["id"]? || "") || raise ApiFailure.new(404, "organization_not_found")
      req = PlatformInstanceLimitRequest.from_context(context, pre_read: @params.try(&.json))
      begin
        @ledger.not_nil!.platform_set_instance_limit(org_id, req.max_instances, "account:#{user.account_id}")
      rescue ex : JoobQUI::Licensing::Failure
        raise ApiFailure.new(ex.http_status, ex.code)
      end
      Json(Views::EmptyObject).empty
    end
  end

  # Platform Creator Endpoints

  # Whether *user* may act as the platform admin: a person signed in themselves (a console session or their own
  # token), never a credential made for automation (a machine client) or scoped to one environment, even when its
  # owner is a platform admin. Platform actions grant and revoke licences of every organization.
  def self.platform_admin?(ledger : JoobQUI::Licensing::Ledger, user : Principal) : Bool
    user.kind == "human" && user.environment_id.nil? && ledger.platform_admin?(user.account_id)
  end

  def self.platform_admin!(ledger : JoobQUI::Licensing::Ledger, principal) : Principal
    user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
    raise ApiFailure.new(403, "forbidden_role") unless platform_admin?(ledger, user)
    user
  end

  struct PlatformOrganizationsEndpoint
    include Azu::Endpoint(Azu::Request, Json(Array(Records::PlatformOrganization)))

    get "/v1/platform/organizations"
    require_role :admin
    require_scopes "console:read"
    summary "List all customer organizations for platform administrator"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Array(Records::PlatformOrganization))
      ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      Json(Array(Records::PlatformOrganization)).new(@ledger.not_nil!.platform_organizations)
    end
  end

  struct PlatformLicenseOverrideEndpoint
    include Azu::Endpoint(PlatformLicenseOverrideRequest, Json(Views::EmptyObject))

    patch "/v1/platform/organizations/:id/license"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Override customer organization license tier and entitlements"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      org_id = UUID.new(params.path["id"])
      req = PlatformLicenseOverrideRequest.from_context(context, pre_read: @params.try(&.json))
      @ledger.not_nil!.platform_override_license(org_id, req)
      Json(Views::EmptyObject).empty
    end
  end

  struct PlatformDeploymentsEndpoint
    include Azu::Endpoint(Azu::Request, Json(Array(Records::PlatformDeployment)))

    get "/v1/platform/deployments"
    require_role :admin
    require_scopes "console:read"
    summary "List all customer deployments across organizations"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Array(Records::PlatformDeployment))
      ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      Json(Array(Records::PlatformDeployment)).new(@ledger.not_nil!.platform_deployments)
    end
  end

  struct PlatformDeploymentDisableEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))

    post "/v1/platform/deployments/:id/disable"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Globally disable a customer deployment"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      id = UUID.new(params.path["id"])
      @ledger.not_nil!.platform_set_deployment_disabled(id, true)
      Json(Views::EmptyObject).empty
    end
  end

  struct PlatformDeploymentEnableEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))

    post "/v1/platform/deployments/:id/enable"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Globally re-enable a customer deployment"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      id = UUID.new(params.path["id"])
      @ledger.not_nil!.platform_set_deployment_disabled(id, false)
      Json(Views::EmptyObject).empty
    end
  end

  struct LicensingProTokenEndpoint
    include Azu::Endpoint(LicensingProTokenRequest, Json(Views::LicensingProToken))

    post "/v1/licensing/pro-token"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Start the organization's 14-day trial (once): it is then licensed for one server until the trial ends"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::LicensingProToken)
      header "Cache-Control", "no-store"
      header "Pragma", "no-cache"
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "organization_credential_required") unless user.environment_id.nil?
      # The trial exists once per organization: a person spends it, not an automation client.
      raise ApiFailure.new(403, "person_required") unless user.kind == "human"
      req = LicensingProTokenRequest.from_context(context, pre_read: @params.try(&.json))
      begin
        result = @ledger.not_nil!.issue_account_pro_token(user.organization_id, req.type, "account:#{user.account_id}")
        Json(Views::LicensingProToken).new(Views::LicensingProToken.new(token: result[:token], type: result[:type], tier: result[:tier], expires_at: result[:expires_at]))
      rescue ex : JoobQUI::Licensing::Failure
        raise ApiFailure.new(ex.http_status, ex.code)
      end
    end
  end

  struct PlatformProKeyTtlEndpoint
    include Azu::Endpoint(PlatformProKeyTtlRequest, Json(Views::EmptyObject))

    patch "/v1/platform/organizations/:id/pro-key-ttl"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Set a customer organization's per-customer Pro key lifetime (platform admin only)"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      user = ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      org_id = UUID.new(params.path["id"])
      req = PlatformProKeyTtlRequest.from_context(context, pre_read: @params.try(&.json))
      begin
        @ledger.not_nil!.platform_set_pro_key_ttl(org_id, req.pro_key_ttl_days, "account:#{user.account_id}")
      rescue ex : JoobQUI::Licensing::Failure
        raise ApiFailure.new(ex.http_status, ex.code)
      end
      Json(Views::EmptyObject).empty
    end
  end

  struct PlatformProRevokeEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))

    post "/v1/platform/deployments/:id/pro/revoke"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Revoke a deployment's Pro entitlement (platform admin only; takes effect next renewal)"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      user = ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      id = UUID.new(params.path["id"])
      begin
        @ledger.not_nil!.platform_set_pro_revoked(id, true, "account:#{user.account_id}")
      rescue ex : JoobQUI::Licensing::Failure
        raise ApiFailure.new(ex.http_status, ex.code)
      end
      Json(Views::EmptyObject).empty
    end
  end

  struct PlatformProRestoreEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))

    post "/v1/platform/deployments/:id/pro/restore"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Restore a deployment's Pro entitlement (platform admin only)"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::EmptyObject)
      user = ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      id = UUID.new(params.path["id"])
      begin
        @ledger.not_nil!.platform_set_pro_revoked(id, false, "account:#{user.account_id}")
      rescue ex : JoobQUI::Licensing::Failure
        raise ApiFailure.new(ex.http_status, ex.code)
      end
      Json(Views::EmptyObject).empty
    end
  end

  struct PlatformProUsageEndpoint
    include Azu::Endpoint(Azu::Request, Json(Array(Records::ProUsageReport)))

    get "/v1/platform/pro-usage"
    require_role :admin
    require_scopes "console:read"
    summary "Recent Pro usage reports and anomaly flags across all deployments (platform admin only)"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Array(Records::ProUsageReport))
      ControlPlane.platform_admin!(@ledger.not_nil!, principal)
      Json(Array(Records::ProUsageReport)).new(@ledger.not_nil!.pro_usage_reports)
    end
  end

  class LicensingUnavailable
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/v1/licensing"
    post "/v1/licensing/checkout"
    post "/v1/licensing/portal"
    post "/v1/licensing/deployments"
    post "/v1/licensing/deployments/:id/rotate"
    post "/v1/licensing/deployments/:id/disable"
    get "/v1/licensing/authorization"
    post "/v1/licensing/authorizations"
    post "/v1/licensing/device/authorize"
    post "/v1/licensing/device/token"
    post "/v1/licensing/device/lookup"
    post "/v1/licensing/device/approve"
    post "/v1/licensing/device/deny"
    get "/v1/licensing/enrollment-tokens"
    post "/v1/licensing/enrollment-tokens"
    post "/v1/licensing/enrollment-tokens/:id/revoke"
    post "/v1/licensing/enroll"
    post "/v1/licensing/self/disable"
    post "/billing/stripe/webhook"
    public!
    csrf_exempt!
    summary "Billing unconfigured fallback endpoint"

    def initialize(@reason : String)
    end

    def call : JsonResponse
      raise ApiFailure.new(503, @reason)
    end
  end

  class LicensingWebhookUnavailable
    include Azu::Endpoint(Azu::Request, JsonResponse)

    post "/billing/stripe/webhook"
    public!
    csrf_exempt!
    summary "Stripe webhook fallback when Stripe is not configured"

    def initialize(@reason : String)
    end

    def call : JsonResponse
      raise ApiFailure.new(503, @reason)
    end
  end

  # Mounts the licensing routes and returns the Stripe billing service (nil when Stripe is not configured).
  # Refuses to start (ArgumentError) on a billing configuration that would sell broken licences; see
  # `Licensing::BillingConfiguration.from_env`.
  def self.register_licensing(app : Azu::App, db : DB::Database, limiter : RateLimiter, identity : Identity::Runtime? = nil, env = ENV) : JoobQUI::Licensing::Billing?
    configure_auth!(app)
    Identity::OAuthLimits.check = ->(context : HTTP::Server::Context, flow : String, client : String?) { ControlPlane.oauth_allowed?(limiter, context, flow, client) }
    billing = nil.as(JoobQUI::Licensing::Billing?)
    checkout_open = JoobQUI::Licensing::CheckoutMode.open?(env)
    if JoobQUI::Licensing::BillingConfiguration.configured?(env)
      settings = JoobQUI::Licensing::BillingConfiguration.from_env(env, identity.try(&.settings.issuer))
      ledger = JoobQUI::Licensing::Ledger.new(db, (env["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity, grace_days: settings.grace_days)
      gateway = JoobQUI::Licensing::StripeGateway.new(JoobQUI::Licensing::StripeHTTP.new(settings.secret), settings.prices, settings.origin, settings.live?, settings.hosted_domain, settings.terms_consent?)
      ledger.notices = JoobQUI::Licensing::LicenceNotices.from_env(db, ledger.identity_runtime.settings.issuer, env)
      billing = JoobQUI::Licensing::Billing.new(ledger, gateway)
      signature = JoobQUI::Licensing::StripeSignature.new(settings.webhook_secret)
      mount_oauth_endpoints(app)
      app.routes do
        endpoint LicensingSubscriptionEndpoint.new(ledger, billing, limiter, checkout_open, settings.hosted_domain)
        endpoint LicensingCheckoutEndpoint.new(ledger, billing, limiter, checkout_open)
        endpoint LicensingPortalEndpoint.new(ledger, billing, limiter)
        endpoint LicensingRegisterDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingHeartbeatEndpoint.new(ledger, billing, limiter)
        endpoint LicensingRotateDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDisableDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingAuthorizationReadEndpoint.new(ledger, billing, limiter)
        endpoint LicensingAuthorizeEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDeviceAuthorizeEndpoint.new(ledger, limiter)
        endpoint LicensingDeviceTokenEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDeviceReadEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDeviceApproveEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDeviceDenyEndpoint.new(ledger, billing, limiter)
        endpoint LicensingEnrollmentTokensEndpoint.new(ledger, billing, limiter)
        endpoint LicensingEnrollmentTokenCreateEndpoint.new(ledger, billing, limiter)
        endpoint LicensingEnrollmentTokenRevokeEndpoint.new(ledger, billing, limiter)
        endpoint LicensingTokenEnrollEndpoint.new(ledger, billing, limiter)
        endpoint LicensingSelfDisableEndpoint.new(ledger, limiter)
        endpoint LicensingStripeWebhookEndpoint.new(ledger, billing, limiter, signature)
        endpoint PlatformOrganizationsEndpoint.new(ledger)
        endpoint PlatformLicenseOverrideEndpoint.new(ledger)
        endpoint PlatformDeploymentsEndpoint.new(ledger)
        endpoint PlatformDeploymentDisableEndpoint.new(ledger)
        endpoint PlatformDeploymentEnableEndpoint.new(ledger)
        endpoint LicensingProTokenEndpoint.new(ledger)
        endpoint PlatformProKeyTtlEndpoint.new(ledger)
        endpoint PlatformProRevokeEndpoint.new(ledger)
        endpoint PlatformProRestoreEndpoint.new(ledger)
        endpoint PlatformProUsageEndpoint.new(ledger)
        endpoint PlatformInstanceLimitEndpoint.new(ledger)
      end
    elsif identity
      ledger = JoobQUI::Licensing::Ledger.new(db, (env["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity)
      ledger.notices = JoobQUI::Licensing::LicenceNotices.from_env(db, ledger.identity_runtime.settings.issuer, env)
      mount_oauth_endpoints(app)
      app.routes do
        endpoint LicensingSubscriptionEndpoint.new(ledger, nil, limiter, checkout_open)
        endpoint LicensingCheckoutEndpoint.new(ledger, nil, limiter, checkout_open)
        endpoint LicensingPortalEndpoint.new(ledger, nil, limiter)
        endpoint LicensingRegisterDeploymentEndpoint.new(ledger, nil, limiter)
        endpoint LicensingHeartbeatEndpoint.new(ledger, nil, limiter)
        endpoint LicensingRotateDeploymentEndpoint.new(ledger, nil, limiter)
        endpoint LicensingDisableDeploymentEndpoint.new(ledger, nil, limiter)
        endpoint LicensingAuthorizationReadEndpoint.new(ledger, nil, limiter)
        endpoint LicensingAuthorizeEndpoint.new(ledger, nil, limiter)
        endpoint LicensingDeviceAuthorizeEndpoint.new(ledger, limiter)
        endpoint LicensingDeviceTokenEndpoint.new(ledger, nil, limiter)
        endpoint LicensingDeviceReadEndpoint.new(ledger, nil, limiter)
        endpoint LicensingDeviceApproveEndpoint.new(ledger, nil, limiter)
        endpoint LicensingDeviceDenyEndpoint.new(ledger, nil, limiter)
        endpoint LicensingEnrollmentTokensEndpoint.new(ledger, nil, limiter)
        endpoint LicensingEnrollmentTokenCreateEndpoint.new(ledger, nil, limiter)
        endpoint LicensingEnrollmentTokenRevokeEndpoint.new(ledger, nil, limiter)
        endpoint LicensingTokenEnrollEndpoint.new(ledger, nil, limiter)
        endpoint LicensingSelfDisableEndpoint.new(ledger, limiter)
        endpoint LicensingWebhookUnavailable.new("billing_not_configured")
        endpoint PlatformOrganizationsEndpoint.new(ledger)
        endpoint PlatformLicenseOverrideEndpoint.new(ledger)
        endpoint PlatformDeploymentsEndpoint.new(ledger)
        endpoint PlatformDeploymentDisableEndpoint.new(ledger)
        endpoint PlatformDeploymentEnableEndpoint.new(ledger)
        endpoint LicensingProTokenEndpoint.new(ledger)
        endpoint PlatformProKeyTtlEndpoint.new(ledger)
        endpoint PlatformProRevokeEndpoint.new(ledger)
        endpoint PlatformProRestoreEndpoint.new(ledger)
        endpoint PlatformProUsageEndpoint.new(ledger)
        endpoint PlatformInstanceLimitEndpoint.new(ledger)
      end
    else
      ledger = JoobQUI::Licensing::Ledger.new(db)
      app.routes do
        endpoint LicensingHeartbeatEndpoint.new(ledger, nil, limiter)
        endpoint PlatformOrganizationsEndpoint.new(ledger)
        endpoint PlatformLicenseOverrideEndpoint.new(ledger)
        endpoint PlatformDeploymentsEndpoint.new(ledger)
        endpoint PlatformDeploymentDisableEndpoint.new(ledger)
        endpoint PlatformDeploymentEnableEndpoint.new(ledger)
        endpoint LicensingProTokenEndpoint.new(ledger)
        endpoint PlatformProKeyTtlEndpoint.new(ledger)
        endpoint PlatformProRevokeEndpoint.new(ledger)
        endpoint PlatformProRestoreEndpoint.new(ledger)
        endpoint PlatformProUsageEndpoint.new(ledger)
        endpoint PlatformInstanceLimitEndpoint.new(ledger)
        endpoint LicensingUnavailable.new("billing_not_configured")
      end
    end
    billing
  end
end
