require "azu"
require "authly"
require "../../../config/initializers/cookies"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/licensing_requests"
require "../../services/licensing/billing"
require "../../services/control_plane/jobs"

module JoobQUI::ControlPlane
  class LicensingHTTP
    include Azu::Endpoint(LicensingRequest, JsonResponse)

    def initialize(
      @ledger : JoobQUI::Licensing::LicenseStore,
      @billing : JoobQUI::Licensing::Billing,
      @limiter : RateLimiter,
      @action : String,
      @signature : JoobQUI::Licensing::StripeSignature? = nil,
    ); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      header "Cache-Control", "no-store"
      header "Pragma", "no-cache"
      if @action == "webhook"
        text = bounded_body(65536)
        event = @signature.not_nil!.verify(text, header["Stripe-Signature"]?.to_s)
        @billing.event(event)
        return JsonResponse.empty
      end
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      actor = JoobQUI::Licensing::Actor.new(user.organization_id, user.account_id, user.role.to_s.downcase, !user.environment_id.nil?)
      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("license:account:#{actor.organization_id}:#{actor.account_id}", 30)
      body = method.get? ? JSON.parse("{}") : JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      LicensingRequest.validate_empty!(body) if @action.in?("checkout", "portal", "disable")
      case @action
      when "status"
        active = @billing.refresh(actor.organization_id)
        deployments = @ledger.deployments(actor.organization_id).map { |d| Views::LicensingDeploymentSummary.new(id: d.id, origin: d.origin, disabled: d.disabled) }
        JsonResponse.new(Views::LicensingStatus.new(eligible: active, status: @ledger.status(actor.organization_id), deployments: deployments))
      when "checkout"
        JsonResponse.new(Views::LicensingUrl.new(url: @billing.checkout(actor, header["Idempotency-Key"]?.to_s)))
      when "portal"
        JsonResponse.new(Views::LicensingUrl.new(url: @billing.portal(actor)))
      when "register"
        @billing.refresh(actor.organization_id)
        reg_req = LicensingRegisterDeploymentRequest.from_payload(body)
        deployment, secret = @ledger.register(actor, reg_req.origin)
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
        @ledger.disable(actor, UUID.new(raw_id))
        JsonResponse.empty
      when "authorization"
        id = UUID.new(params.query["client_id"]?.to_s)
        target = @ledger.deployment(actor, id)
        active = @billing.refresh(actor.organization_id)
        JsonResponse.new(Views::LicensingAuthorization.new(deployment_id: target.id, origin: target.origin, callback_uri: target.callback, eligible: active))
      when "authorize"
        auth_req = LicensingAuthorizeRequest.from_payload(body)
        @billing.refresh(actor.organization_id)
        browser = cookies[JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE]?.try(&.value) || raise ApiFailure.new(401, "browser_session_required")
        url = @ledger.authorize_oidc(actor, auth_req.client_uuid, browser, auth_req.challenge, auth_req.state, auth_req.redirect_uri, auth_req.resolved_scope, auth_req.resolved_nonce)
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
      text = IO::Memory.new
      context.request.body.try { |io| IO.copy(io, text, limit + 1) }
      raise ApiFailure.new(413, "request_too_large") if text.size > limit
      raise ApiFailure.new(422, "json_too_deep") if BoundedJSON.depth(text.to_s) > 32
      text.to_s
    end
  end

  class LicensingUnavailable
    include Azu::Endpoint(LicensingRequest, JsonResponse)

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      raise ApiFailure.new(503, "billing_not_configured")
    end
  end

  def self.register_licensing(app : Azu::App, db : DB::Database, limiter : RateLimiter, identity : Identity::Runtime? = nil) : Nil
    paths = {"GET /v1/licensing" => "status", "POST /v1/licensing/checkout" => "checkout", "POST /v1/licensing/portal" => "portal", "POST /v1/licensing/deployments" => "register", "POST /v1/licensing/deployments/:id/disable" => "disable", "GET /v1/licensing/authorization" => "authorization", "POST /v1/licensing/authorizations" => "authorize", "POST /billing/stripe/webhook" => "webhook"}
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
      app.router.mount_authly
    end
    paths.each do |route, action|
      method, path = route.split(' ', 2)
      endpoint = configured ? LicensingHTTP.new(ledger.not_nil!, billing.not_nil!, limiter, action, signature) : LicensingUnavailable.new
      if method == "GET"
        app.router.get path, endpoint
      elsif path == "/billing/stripe/webhook"
        app.router.post path, endpoint, public: true, csrf_exempt: true
      else
        app.router.post path, endpoint
      end
    end
  end
end
