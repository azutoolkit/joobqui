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
      billing = billing.not_nil!
      limiter = limiter.not_nil!
      if action == "webhook"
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
      LicensingRequest.validate_empty!(body) if action.in?("checkout", "portal", "disable")
      case action
      when "status"
        active = billing.refresh(actor.organization_id)
        deployments = ledger.deployments(actor.organization_id).map { |d| Views::LicensingDeploymentSummary.new(id: d.id, origin: d.origin, disabled: d.disabled) }
        JsonResponse.new(Views::LicensingStatus.new(eligible: active, status: ledger.status(actor.organization_id), deployments: deployments))
      when "checkout"
        JsonResponse.new(Views::LicensingUrl.new(url: billing.checkout(actor, header["Idempotency-Key"]?.to_s)))
      when "portal"
        JsonResponse.new(Views::LicensingUrl.new(url: billing.portal(actor)))
      when "register"
        billing.refresh(actor.organization_id)
        reg_req = LicensingRegisterDeploymentRequest.from_payload(body)
        deployment, secret = ledger.register(actor, reg_req.origin)
        JsonResponse.new(
          Views::LicensingRegistered.new(
            deployment_id: deployment.id,
            organization_id: deployment.organization_id,
            client_secret: secret,
            callback_uri: deployment.callback,
          ),
          status: 201,
        )
      when "disable"
        raw_id = params.path["id"]? || context.request.path.split('/')[-2]
        ledger.disable(actor, UUID.new(raw_id))
        JsonResponse.empty
      when "authorization"
        id = UUID.new(params.query["client_id"]?.to_s)
        target = ledger.deployment(actor, id)
        active = billing.refresh(actor.organization_id)
        JsonResponse.new(Views::LicensingAuthorization.new(deployment_id: target.id, origin: target.origin, callback_uri: target.callback, eligible: active))
      when "authorize"
        auth_req = LicensingAuthorizeRequest.from_payload(body)
        billing.refresh(actor.organization_id)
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

  class LicensingUnavailable
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/v1/licensing"
    post "/v1/licensing/checkout"
    post "/v1/licensing/portal"
    post "/v1/licensing/deployments"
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

  def self.register_licensing(app : Azu::App, db : DB::Database, limiter : RateLimiter, identity : Identity::Runtime? = nil) : Nil
    configure_auth!(app)
    configured = %w[JOOBQUI_STRIPE_SECRET_KEY JOOBQUI_STRIPE_SECRET_KEY_FILE JOOBQUI_STRIPE_WEBHOOK_SECRET JOOBQUI_STRIPE_WEBHOOK_SECRET_FILE JOOBQUI_STRIPE_SELF_HOSTED_PRICE].any? { |key| ENV.has_key?(key) }
    if configured
      ledger = JoobQUI::Licensing::Ledger.new(db, (ENV["JOOBQUI_SELF_HOSTED_MAX_DEPLOYMENTS"]? || "1").to_i, identity)
      secret = Configuration.secret(ENV, "JOOBQUI_STRIPE_SECRET_KEY")
      webhook = Configuration.secret(ENV, "JOOBQUI_STRIPE_WEBHOOK_SECRET")
      origin = ENV["JOOBQUI_PUBLIC_ORIGIN"]? || raise ArgumentError.new("Missing JOOBQUI_PUBLIC_ORIGIN")
      price = ENV["JOOBQUI_STRIPE_SELF_HOSTED_PRICE"]? || raise ArgumentError.new("Missing JOOBQUI_STRIPE_SELF_HOSTED_PRICE")
      raise ArgumentError.new("JOOBQUI_STRIPE_LIVE_MODE must be true or false") unless %w[true false].includes?(ENV["JOOBQUI_STRIPE_LIVE_MODE"]? || "true")
      gateway = JoobQUI::Licensing::StripeGateway.new(JoobQUI::Licensing::StripeHTTP.new(secret), price, origin, ENV["JOOBQUI_STRIPE_LIVE_MODE"]? != "false")
      billing = JoobQUI::Licensing::Billing.new(ledger, gateway)
      signature = JoobQUI::Licensing::StripeSignature.new(webhook)
      mount_oauth_endpoints(app)
      app.routes do
        endpoint LicensingSubscriptionEndpoint.new(ledger, billing, limiter)
        endpoint LicensingCheckoutEndpoint.new(ledger, billing, limiter)
        endpoint LicensingPortalEndpoint.new(ledger, billing, limiter)
        endpoint LicensingRegisterDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingDisableDeploymentEndpoint.new(ledger, billing, limiter)
        endpoint LicensingAuthorizationReadEndpoint.new(ledger, billing, limiter)
        endpoint LicensingAuthorizeEndpoint.new(ledger, billing, limiter)
        endpoint LicensingStripeWebhookEndpoint.new(ledger, billing, limiter, signature)
      end
    else
      app.routes do
        endpoint LicensingUnavailable.new("billing_not_configured")
      end
    end
  end
end
