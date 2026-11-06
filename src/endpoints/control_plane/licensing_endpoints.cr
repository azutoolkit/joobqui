module JoobQUI::ControlPlane
  module LicensingEndpointAction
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
      actor = JoobQUI::Licensing::Actor.new(user.organization_id, user.account_id, user.role.to_s.downcase, !user.environment_id.nil?)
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
            reported_version: d.reported_version
          )
        end
        billing_row = ledger.is_a?(JoobQUI::Licensing::Ledger) ? ledger.as(JoobQUI::Licensing::Ledger).db.query_one?(
          "SELECT tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, pro_key_ttl_days FROM billing_accounts WHERE organization_id=$1",
          actor.organization_id,
          as: {String, Int32, Int32, Bool, Bool, Time?, Int32?}
        ) : nil
        tier = billing_row ? billing_row[0] : "starter"
        max_users = billing_row ? billing_row[1] : 5
        max_deployments = billing_row ? billing_row[2] : 1
        sso_allowed = billing_row ? billing_row[3] : false
        manual_override = billing_row ? billing_row[4] : false
        paid_until = billing_row ? billing_row[5] : nil
        pro_key_ttl_days = billing_row ? billing_row[6] : nil

        # Pro key preview: what the next renewal would issue for this organisation. The portal never stores the
        # minted Pro token (it is stateless and distributed to deployments); this previews its type and expiry.
        pro_key_type = "none"
        pro_key_expires_at = nil.as(Time?)
        if active && ledger.is_a?(JoobQUI::Licensing::Ledger)
          led = ledger.as(JoobQUI::Licensing::Ledger)
          if led.pro_issuer && (pu = paid_until)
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
            self_serve_tiers: billing ? billing.tiers : [] of String,
            billing_portal: !billing.nil? && !ledger.customer(actor.organization_id).nil?,
            pro_key_ttl_days: pro_key_ttl_days,
            pro_key_type: pro_key_type,
            pro_key_expires_at: pro_key_expires_at,
          )
        )
      when "checkout"
        raise ApiFailure.new(503, "billing_not_configured") unless billing
        tier = body["tier"]?.try(&.as_s?) || "starter"
        JsonResponse.new(Views::LicensingUrl.new(url: billing.checkout(actor, header["Idempotency-Key"]?.to_s, tier: tier)))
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

      raise ApiFailure.new(429, "rate_limited") unless limiter.allow?("license:heartbeat:#{deployment_id}", 60)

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
      )

      JsonResponse.new(Views::LicensingHeartbeat.new(entitlement))
    rescue ex : JoobQUI::Licensing::Failure
      raise ApiFailure.new(ex.http_status, ex.code)
    rescue ex : ApiFailure
      raise ex
    rescue ex : ArgumentError | TypeCastError | KeyError | JSON::ParseException
      raise ApiFailure.new(422, "invalid_license_request")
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

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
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

    def initialize(@ledger : JoobQUI::Licensing::LicenseStore?, @billing : JoobQUI::Licensing::Billing?, @limiter : RateLimiter?)
    end

    def call : Json(Views::LicensingUrl)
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

  # Platform Creator Endpoints

  struct PlatformOrganizationsEndpoint
    include Azu::Endpoint(Azu::Request, Json(Array(Records::PlatformOrganization)))

    get "/v1/platform/organizations"
    require_role :admin
    require_scopes "console:read"
    summary "List all customer organizations for platform administrator"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Array(Records::PlatformOrganization))
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
    summary "Mint a free Pro key (trial, once per organization, or developer) to set as JOOBQ_PRO_LICENSE"

    def initialize(@ledger : JoobQUI::Licensing::Ledger?)
    end

    def call : Json(Views::LicensingProToken)
      header "Cache-Control", "no-store"
      header "Pragma", "no-cache"
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "organization_credential_required") unless user.environment_id.nil?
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "forbidden_role") unless @ledger.not_nil!.platform_admin?(user.account_id)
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
    billing = nil.as(JoobQUI::Licensing::Billing?)
    if JoobQUI::Licensing::BillingConfiguration.configured?(env)
      settings = JoobQUI::Licensing::BillingConfiguration.from_env(env, identity.try(&.settings.issuer))
      ledger = JoobQUI::Licensing::Ledger.new(db, (env["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity, grace_days: settings.grace_days)
      gateway = JoobQUI::Licensing::StripeGateway.new(JoobQUI::Licensing::StripeHTTP.new(settings.secret), settings.prices, settings.origin, settings.live?)
      billing = JoobQUI::Licensing::Billing.new(ledger, gateway)
      signature = JoobQUI::Licensing::StripeSignature.new(settings.webhook_secret)
      mount_oauth_endpoints(app)
      app.routes do
        endpoint LicensingSubscriptionEndpoint.new(ledger, billing, limiter)
        endpoint LicensingCheckoutEndpoint.new(ledger, billing, limiter)
        endpoint LicensingPortalEndpoint.new(ledger, billing, limiter)
        endpoint LicensingRegisterDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingHeartbeatEndpoint.new(ledger, billing, limiter)
        endpoint LicensingRotateDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDisableDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingAuthorizationReadEndpoint.new(ledger, billing, limiter)
        endpoint LicensingAuthorizeEndpoint.new(ledger, billing, limiter)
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
      end
    elsif identity
      ledger = JoobQUI::Licensing::Ledger.new(db, (env["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity)
      mount_oauth_endpoints(app)
      app.routes do
        endpoint LicensingSubscriptionEndpoint.new(ledger, nil, limiter)
        endpoint LicensingCheckoutEndpoint.new(ledger, nil, limiter)
        endpoint LicensingPortalEndpoint.new(ledger, nil, limiter)
        endpoint LicensingRegisterDeploymentEndpoint.new(ledger, nil, limiter)
        endpoint LicensingHeartbeatEndpoint.new(ledger, nil, limiter)
        endpoint LicensingRotateDeploymentEndpoint.new(ledger, nil, limiter)
        endpoint LicensingDisableDeploymentEndpoint.new(ledger, nil, limiter)
        endpoint LicensingAuthorizationReadEndpoint.new(ledger, nil, limiter)
        endpoint LicensingAuthorizeEndpoint.new(ledger, nil, limiter)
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
        endpoint LicensingUnavailable.new("billing_not_configured")
      end
    end
    billing
  end
end
