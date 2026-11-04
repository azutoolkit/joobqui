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
          "SELECT tier, max_users, max_deployments, sso_allowed, manual_override, paid_until FROM billing_accounts WHERE organization_id=$1",
          actor.organization_id,
          as: {String, Int32, Int32, Bool, Bool, Time?}
        ) : nil
        tier = billing_row ? billing_row[0] : "starter"
        max_users = billing_row ? billing_row[1] : 5
        max_deployments = billing_row ? billing_row[2] : 1
        sso_allowed = billing_row ? billing_row[3] : false
        manual_override = billing_row ? billing_row[4] : false
        paid_until = billing_row ? billing_row[5] : nil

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

      raw_json = @params.try(&.json) || context.request.body.try(&.gets_to_end) || "{}"
      body = JSON.parse(raw_json.empty? ? "{}" : raw_json)
      hb_req = LicensingHeartbeatRequest.from_payload(body)

      entitlement = ledger.heartbeat(
        deployment_id: deployment_id,
        secret: secret,
        origin: hb_req.origin,
        active_users: hb_req.active_users,
        version: hb_req.version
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
    include Azu::Endpoint(LicensingRequest, Json(Views::LicensingUrl))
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

  def self.register_licensing(app : Azu::App, db : DB::Database, limiter : RateLimiter, identity : Identity::Runtime? = nil) : Nil
    configure_auth!(app)
    configured = %w[JOOBQUI_STRIPE_SECRET_KEY JOOBQUI_STRIPE_SECRET_KEY_FILE JOOBQUI_STRIPE_WEBHOOK_SECRET JOOBQUI_STRIPE_WEBHOOK_SECRET_FILE JOOBQUI_STRIPE_SELF_HOSTED_PRICE JOOBQUI_STRIPE_STARTER_PRICE].any? { |key| ENV.has_key?(key) }
    if configured
      ledger = JoobQUI::Licensing::Ledger.new(db, (ENV["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity)
      secret = Configuration.secret(ENV, "JOOBQUI_STRIPE_SECRET_KEY")
      webhook = Configuration.secret(ENV, "JOOBQUI_STRIPE_WEBHOOK_SECRET")
      origin = ENV["JOOBQUI_PUBLIC_ORIGIN"]? || raise ArgumentError.new("Missing JOOBQUI_PUBLIC_ORIGIN")
      starter_price = ENV["JOOBQUI_STRIPE_STARTER_PRICE"]? || ENV["JOOBQUI_STRIPE_SELF_HOSTED_PRICE"]? || raise ArgumentError.new("Missing JOOBQUI_STRIPE_STARTER_PRICE or JOOBQUI_STRIPE_SELF_HOSTED_PRICE")
      team_price = ENV["JOOBQUI_STRIPE_TEAM_PRICE"]? || starter_price
      enterprise_price = ENV["JOOBQUI_STRIPE_ENTERPRISE_PRICE"]? || starter_price
      prices = {
        "starter"    => starter_price,
        "team"       => team_price,
        "enterprise" => enterprise_price,
      }
      raise ArgumentError.new("JOOBQUI_STRIPE_LIVE_MODE must be true or false") unless %w[true false].includes?(ENV["JOOBQUI_STRIPE_LIVE_MODE"]? || "true")
      gateway = JoobQUI::Licensing::StripeGateway.new(JoobQUI::Licensing::StripeHTTP.new(secret), prices, origin, ENV["JOOBQUI_STRIPE_LIVE_MODE"]? != "false")
      billing = JoobQUI::Licensing::Billing.new(ledger, gateway)
      signature = JoobQUI::Licensing::StripeSignature.new(webhook)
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
      end
    elsif identity
      ledger = JoobQUI::Licensing::Ledger.new(db, (ENV["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity)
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
        endpoint LicensingUnavailable.new("billing_not_configured")
      end
    end
  end
end
