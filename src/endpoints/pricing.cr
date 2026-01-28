module JoobQUI
  class Pricing::Index
    include Endpoint(Request, IndexPage)
    get "/pricing"

    def call : IndexPage
      IndexPage.new
    end
  end

  class Pricing::CheckoutRequest
    include Azu::Request

    getter plan : String
    getter billing_cycle : String

    validate plan, message: "Plan is required.", presence: true
    validate billing_cycle, message: "Billing cycle is required.", presence: true

    def price_key : String
      "#{plan}_#{billing_cycle}"
    end
  end

  class Pricing::CreateCheckout
    include Endpoint(CheckoutRequest, JsonResponse)
    post "/pricing/checkout"

    def call : JsonResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return JsonResponse.new(401, {error: "Please sign in to continue"}.to_json)
      end

      account = AccountRecord.query.where(id: session.user_id).first
      unless account
        return JsonResponse.new(404, {error: "Account not found"}.to_json)
      end

      service = StripeService.new
      subscription = SubscriptionRecord.find_by_account(account.id.not_nil!)

      # Create Stripe customer if doesn't exist
      customer_id = if subscription
                      subscription.stripe_customer_id
                    else
                      new_customer_id = service.create_customer(account)
                      new_subscription = SubscriptionRecord.new(account.id.not_nil!, new_customer_id)
                      new_subscription.save
                      new_customer_id
                    end

      # Build URLs
      base_url = context.request.headers["Origin"]? || "http://localhost:8080"
      success_url = "#{base_url}/pricing/success?session_id={CHECKOUT_SESSION_ID}"
      cancel_url = "#{base_url}/pricing"

      checkout = service.create_checkout_session(
        customer_id,
        checkout_request.price_key,
        success_url,
        cancel_url
      )

      JsonResponse.new(200, {url: checkout["url"]}.to_json)
    rescue ex : StripeService::Error
      Log.error { "Stripe checkout error: #{ex.message}" }
      JsonResponse.new(400, {error: ex.message}.to_json)
    rescue ex
      Log.error { "Checkout error: #{ex.message}" }
      JsonResponse.new(500, {error: "Unable to create checkout session"}.to_json)
    end
  end

  class Pricing::Success
    include Endpoint(Request, SuccessPage)
    get "/pricing/success"

    def call : SuccessPage
      session_id = params["session_id"]?
      SuccessPage.new(session_id)
    end
  end

  class Pricing::Portal
    include Endpoint(Request, Response)
    get "/pricing/portal"

    def call : Response
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return redirect to: "/sessions/new?redirect_to=/pricing/portal", status: 302
      end

      user_id = session.user_id
      unless user_id
        return redirect to: "/pricing", status: 302
      end

      subscription = SubscriptionRecord.find_by_account(user_id)
      unless subscription
        return redirect to: "/pricing", status: 302
      end

      service = StripeService.new
      base_url = context.request.headers["Origin"]? || "http://localhost:8080"
      portal_url = service.create_portal_session(
        subscription.stripe_customer_id,
        "#{base_url}/dashboard"
      )

      redirect to: portal_url, status: 302
    rescue ex
      Log.error { "Portal redirect error: #{ex.message}" }
      redirect to: "/dashboard", status: 302
    end
  end
end
