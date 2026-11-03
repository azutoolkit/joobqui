require "azu"
require "authly"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/licensing_requests"
require "../../services/licensing/billing"
require "../../services/licensing/proof"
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
      @signer : JoobQUI::Licensing::ProofSigner? = nil,
    ); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Pragma"] = "no-cache"
      if @action == "webhook"
        text = bounded_body(context, 65536)
        event = @signature.not_nil!.verify(text, context.request.headers["Stripe-Signature"]?.to_s)
        @billing.event(event)
        return JsonResponse.new("{}")
      end
      if @action.in?("token", "introspect", "revoke")
        params = URI::Params.parse(bounded_body(context, 8192))
        client, client_secret = authenticate_client(context, params)
        raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("license:client:#{client.id}", 6000)
        eligible = @billing.refresh(client.organization_id)
        if @action == "token"
          raise ApiFailure.new(400, "unsupported_grant_type") unless params["grant_type"]? == "authorization_code"
          return JsonResponse.new(@ledger.exchange_response(client, params["code"]?.to_s, params["code_verifier"]?.to_s, params["redirect_uri"]?.to_s, client_secret))
        elsif @action == "revoke"
          @ledger.revoke(client, params["token"]?.to_s)
          return JsonResponse.new("{}")
        else
          identity = @ledger.identity(client, params["token"]?.to_s)
          if identity
            signer = @signer || raise ApiFailure.new(503, "license_signer_not_configured")
            proof = signer.sign(identity, params["token"]?.to_s, params["nonce"]?.to_s)
            return JsonResponse.new({active: true, identity: identity, proof: proof}.to_json)
          end
          return JsonResponse.new({active: false, reason: eligible ? "session_revoked" : "paid_license_required"}.to_json)
        end
      end
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      actor = JoobQUI::Licensing::Actor.new(principal.organization_id, principal.account_id, principal.role.to_s.downcase, !principal.environment_id.nil?)
      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("license:account:#{actor.organization_id}:#{actor.account_id}", 30)
      body = context.request.method == "GET" ? JSON.parse("{}") : JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      raise ApiFailure.new(422, "invalid_license_request") if @action.in?("checkout", "portal", "disable") && !body.as_h.empty?
      status_code = 200
      result = case @action
               when "status"
                 active = @billing.refresh(actor.organization_id)
                 {eligible: active, status: @ledger.status(actor.organization_id), deployments: @ledger.deployments(actor.organization_id).map { |d| {id: d.id, origin: d.origin, disabled: d.disabled} }}.to_json
               when "checkout"
                 {url: @billing.checkout(actor, context.request.headers["Idempotency-Key"]?.to_s)}.to_json
               when "portal"
                 {url: @billing.portal(actor)}.to_json
               when "register"
                 @billing.refresh(actor.organization_id)
                 raise ApiFailure.new(422, "invalid_deployment_request") unless body.as_h.keys == ["origin"]
                 deployment, secret = @ledger.register(actor, body["origin"].as_s)
                 status_code = 201
                 {deployment_id: deployment.id, organization_id: deployment.organization_id, client_secret: secret, callback_uri: deployment.callback}.to_json
               when "disable"
                 @ledger.disable(actor, UUID.new(context.request.path.split('/')[-2]))
                 "{}"
               when "authorization"
                 params = context.request.query_params
                 id = UUID.new(params["client_id"]?.to_s)
                 target = @ledger.deployment(actor, id)
                 active = @billing.refresh(actor.organization_id)
                 {deployment_id: target.id, origin: target.origin, callback_uri: target.callback, eligible: active}.to_json
               when "authorize"
                 raise ApiFailure.new(422, "invalid_authorization_request") unless (body.as_h.keys - %w[challenge client_id redirect_uri state scope nonce]).empty? && %w[challenge client_id redirect_uri state].all? { |key| body.as_h.has_key?(key) }
                 @billing.refresh(actor.organization_id)
                 browser = context.request.cookies["joobqui.control_session"]?.try(&.value) || raise ApiFailure.new(401, "browser_session_required")
                 url = @ledger.authorize_oidc(actor, UUID.new(body["client_id"].as_s), browser, body["challenge"].as_s, body["state"].as_s, body["redirect_uri"].as_s, body["scope"]?.try(&.as_s) || "selfhost:operate", body["nonce"]?.try(&.as_s) || "")
                 {redirect_uri: url}.to_json
               else
                 raise ApiFailure.new(404, "not_found")
               end
      JsonResponse.new(result, status: status_code)
    rescue ex : JoobQUI::Licensing::Failure
      failure(context, ex.http_status, ex.code)
    rescue ex : ApiFailure
      failure(context, ex.http_status, ex.code)
    rescue ex : ArgumentError | TypeCastError | KeyError | JSON::ParseException
      raise ApiFailure.new(422, "invalid_license_request")
    end

    private def failure(context, status, code) : JsonResponse
      if @action.in?("token", "introspect", "revoke")
        headers = {} of String => String
        headers["Retry-After"] = "60" if status == 429
        headers["WWW-Authenticate"] = "Basic realm=joobqui-licensing" if status == 401
        JsonResponse.new({error: code}.to_json, status: status, headers: headers)
      else
        raise ApiFailure.new(status, code)
      end
    end

    private def authenticate_client(context, params)
      context.request.body = params.to_s
      id, secret = Authly::ClientAuthentication.credentials(context)
      {@ledger.client(UUID.new(id.to_s), secret.to_s), secret.to_s}
    rescue ArgumentError | Base64::Error
      raise ApiFailure.new(401, "invalid_client")
    end

    private def bounded_body(context, limit)
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';')[0] == (@action == "webhook" ? "application/json" : "application/x-www-form-urlencoded")
      text = IO::Memory.new
      context.request.body.try { |io| IO.copy(io, text, limit + 1) }
      raise ApiFailure.new(413, "request_too_large") if text.size > limit
      raise ApiFailure.new(422, "json_too_deep") if @action == "webhook" && BoundedJSON.depth(text.to_s) > 32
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
    paths = {"GET /v1/licensing" => "status", "POST /v1/licensing/checkout" => "checkout", "POST /v1/licensing/portal" => "portal", "POST /v1/licensing/deployments" => "register", "POST /v1/licensing/deployments/:id/disable" => "disable", "GET /v1/licensing/authorization" => "authorization", "POST /v1/licensing/authorizations" => "authorize", "POST /oauth/token" => "token", "POST /oauth/introspect" => "introspect", "POST /oauth/revoke" => "revoke", "POST /billing/stripe/webhook" => "webhook"}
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
      signing_key = Configuration.secret(ENV, "JOOBQUI_LICENSE_SIGNING_KEY")
      signing_id = ENV["JOOBQUI_LICENSE_SIGNING_KEY_ID"]? || raise ArgumentError.new("Missing JOOBQUI_LICENSE_SIGNING_KEY_ID")
      signer = JoobQUI::Licensing::ProofSigner.new(signing_id, signing_key, origin, ENV["JOOBQUI_STRIPE_LIVE_MODE"]? != "false")
    end
    paths.each do |route, action|
      method, path = route.split(' ', 2)
      endpoint = configured ? LicensingHTTP.new(ledger.not_nil!, billing.not_nil!, limiter, action, signature, signer) : LicensingUnavailable.new
      if method == "GET"
        app.router.get path, endpoint
      else
        app.router.post path, endpoint
      end
    end
  end
end
