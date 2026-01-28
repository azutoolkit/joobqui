require "http/client"
require "json"
require "openssl/hmac"

module JoobQUI
  class StripeService < BaseService
    STRIPE_API_BASE = "https://api.stripe.com/v1"

    # Environment configuration
    class_getter secret_key : String { ENV.fetch("STRIPE_SECRET_KEY", "") }
    class_getter publishable_key : String { ENV.fetch("STRIPE_PUBLISHABLE_KEY", "") }
    class_getter webhook_secret : String { ENV.fetch("STRIPE_WEBHOOK_SECRET", "") }

    # Price IDs for different plans
    PRICE_IDS = {
      "team_monthly"       => ENV.fetch("STRIPE_PRICE_TEAM_MONTHLY", ""),
      "team_yearly"        => ENV.fetch("STRIPE_PRICE_TEAM_YEARLY", ""),
      "enterprise_monthly" => ENV.fetch("STRIPE_PRICE_ENTERPRISE_MONTHLY", ""),
      "enterprise_yearly"  => ENV.fetch("STRIPE_PRICE_ENTERPRISE_YEARLY", ""),
    }

    class Error < Exception; end

    # Create a Stripe customer for an account
    def create_customer(account : AccountRecord) : String
      response = stripe_post("/customers", {
        "email"    => account.email,
        "name"     => account.username,
        "metadata" => {"account_id" => account.id.to_s},
      })

      customer_id = response["id"]?.try(&.as_s)
      raise Error.new("Failed to create Stripe customer") unless customer_id
      customer_id
    end

    # Create a checkout session for subscription
    def create_checkout_session(
      customer_id : String,
      price_key : String,
      success_url : String,
      cancel_url : String,
    ) : Hash(String, String)
      price_id = PRICE_IDS[price_key]?
      raise Error.new("Invalid price key: #{price_key}") if price_id.nil? || price_id.empty?

      response = stripe_post("/checkout/sessions", {
        "customer"              => customer_id,
        "mode"                  => "subscription",
        "line_items"            => [{"price" => price_id, "quantity" => 1}],
        "success_url"           => success_url,
        "cancel_url"            => cancel_url,
        "allow_promotion_codes" => "true",
      })

      session_id = response["id"]?.try(&.as_s)
      session_url = response["url"]?.try(&.as_s)

      raise Error.new("Failed to create checkout session") unless session_id && session_url

      {"session_id" => session_id, "url" => session_url}
    end

    # Create a billing portal session for subscription management
    def create_portal_session(customer_id : String, return_url : String) : String
      response = stripe_post("/billing_portal/sessions", {
        "customer"   => customer_id,
        "return_url" => return_url,
      })

      portal_url = response["url"]?.try(&.as_s)
      raise Error.new("Failed to create portal session") unless portal_url
      portal_url
    end

    # Cancel a subscription
    def cancel_subscription(subscription_id : String, at_period_end : Bool = true) : Bool
      if at_period_end
        stripe_post("/subscriptions/#{subscription_id}", {
          "cancel_at_period_end" => "true",
        })
      else
        stripe_delete("/subscriptions/#{subscription_id}")
      end
      true
    rescue
      false
    end

    # Verify webhook signature
    def verify_webhook_signature(payload : String, signature : String?) : Bool
      webhook_secret = StripeService.webhook_secret
      return false if signature.nil? || webhook_secret.empty?

      # Parse signature header
      elements = signature.split(",").map do |part|
        key, value = part.split("=", 2)
        {key, value}
      end.to_h

      timestamp = elements["t"]?
      signatures = elements.select { |k, _| k.starts_with?("v1") }.values

      return false if timestamp.nil? || signatures.empty?

      # Check timestamp tolerance (5 minutes)
      timestamp_int = timestamp.to_i64
      current_time = Time.utc.to_unix
      return false if (current_time - timestamp_int).abs > 300

      # Compute expected signature
      signed_payload = "#{timestamp}.#{payload}"
      expected_signature = OpenSSL::HMAC.hexdigest(:sha256, webhook_secret, signed_payload)

      # Constant-time comparison
      signatures.any? { |sig| secure_compare(sig, expected_signature) }
    end

    # Handle webhook events
    def handle_webhook_event(event_type : String, data : JSON::Any) : Hash(String, String | Bool)
      execute_operation("handle_webhook_#{event_type}") do
        case event_type
        when "checkout.session.completed"
          handle_checkout_completed(data)
        when "customer.subscription.created"
          handle_subscription_created(data)
        when "customer.subscription.updated"
          handle_subscription_updated(data)
        when "customer.subscription.deleted"
          handle_subscription_deleted(data)
        when "invoice.payment_failed"
          handle_payment_failed(data)
        when "invoice.payment_succeeded"
          handle_payment_succeeded(data)
        else
          Log.info { "Unhandled Stripe webhook event: #{event_type}" }
          success_response("Event ignored")
        end
      end
    end

    private def handle_checkout_completed(data : JSON::Any) : Hash(String, String | Bool)
      customer_id = data["customer"]?.try(&.as_s)
      subscription_id = data["subscription"]?.try(&.as_s)

      return failure_response("Missing customer or subscription ID") unless customer_id && subscription_id

      subscription = SubscriptionRecord.find_by_stripe_customer(customer_id)
      return failure_response("Subscription not found for customer") unless subscription

      # Update with Stripe subscription ID
      subscription.stripe_subscription_id = subscription_id
      subscription.status = SubscriptionRecord::STATUS_ACTIVE
      subscription.updated_at = Time.utc
      subscription.save

      Log.info { "Checkout completed for customer #{customer_id}" }
      success_response("Checkout completed")
    end

    private def handle_subscription_created(data : JSON::Any) : Hash(String, String | Bool)
      handle_subscription_updated(data)
    end

    private def handle_subscription_updated(data : JSON::Any) : Hash(String, String | Bool)
      subscription_id = data["id"]?.try(&.as_s)
      customer_id = data["customer"]?.try(&.as_s)
      status = data["status"]?.try(&.as_s)

      return failure_response("Missing subscription data") unless subscription_id && customer_id

      subscription = SubscriptionRecord.find_by_stripe_subscription(subscription_id) ||
                     SubscriptionRecord.find_by_stripe_customer(customer_id)

      return failure_response("Subscription not found") unless subscription

      # Update subscription details
      subscription.stripe_subscription_id = subscription_id
      subscription.status = map_stripe_status(status)

      if period_start = data["current_period_start"]?.try(&.as_i64)
        subscription.current_period_start = Time.unix(period_start)
      end

      if period_end = data["current_period_end"]?.try(&.as_i64)
        subscription.current_period_end = Time.unix(period_end)
      end

      if trial_end = data["trial_end"]?.try(&.as_i64?)
        subscription.trial_ends_at = trial_end ? Time.unix(trial_end) : nil
      end

      # Extract plan from price
      if items = data["items"]?.try(&.["data"]?.try(&.as_a.first?))
        if price_id = items["price"]?.try(&.["id"]?.try(&.as_s))
          subscription.stripe_price_id = price_id
          subscription.plan = plan_from_price_id(price_id)
        end
      end

      subscription.updated_at = Time.utc
      subscription.save

      Log.info { "Subscription #{subscription_id} updated to status: #{status}" }
      success_response("Subscription updated")
    end

    private def handle_subscription_deleted(data : JSON::Any) : Hash(String, String | Bool)
      subscription_id = data["id"]?.try(&.as_s)
      return failure_response("Missing subscription ID") unless subscription_id

      subscription = SubscriptionRecord.find_by_stripe_subscription(subscription_id)
      return failure_response("Subscription not found") unless subscription

      subscription.status = SubscriptionRecord::STATUS_CANCELED
      subscription.updated_at = Time.utc
      subscription.save

      Log.info { "Subscription #{subscription_id} canceled" }
      success_response("Subscription canceled")
    end

    private def handle_payment_failed(data : JSON::Any) : Hash(String, String | Bool)
      customer_id = data["customer"]?.try(&.as_s)
      return failure_response("Missing customer ID") unless customer_id

      subscription = SubscriptionRecord.find_by_stripe_customer(customer_id)
      return failure_response("Subscription not found") unless subscription

      subscription.status = SubscriptionRecord::STATUS_PAST_DUE
      subscription.updated_at = Time.utc
      subscription.save

      Log.warn { "Payment failed for customer #{customer_id}" }
      success_response("Payment failure recorded")
    end

    private def handle_payment_succeeded(data : JSON::Any) : Hash(String, String | Bool)
      customer_id = data["customer"]?.try(&.as_s)
      return failure_response("Missing customer ID") unless customer_id

      subscription = SubscriptionRecord.find_by_stripe_customer(customer_id)
      return success_response("No subscription to update") unless subscription

      if subscription.status == SubscriptionRecord::STATUS_PAST_DUE
        subscription.status = SubscriptionRecord::STATUS_ACTIVE
        subscription.updated_at = Time.utc
        subscription.save
        Log.info { "Payment succeeded, subscription reactivated for customer #{customer_id}" }
      end

      success_response("Payment recorded")
    end

    private def map_stripe_status(status : String?) : String
      case status
      when "active"   then SubscriptionRecord::STATUS_ACTIVE
      when "trialing" then SubscriptionRecord::STATUS_TRIALING
      when "past_due" then SubscriptionRecord::STATUS_PAST_DUE
      when "canceled" then SubscriptionRecord::STATUS_CANCELED
      when "unpaid"   then SubscriptionRecord::STATUS_UNPAID
      else                 SubscriptionRecord::STATUS_ACTIVE
      end
    end

    private def plan_from_price_id(price_id : String) : String
      PRICE_IDS.each do |key, value|
        if value == price_id
          return SubscriptionRecord::PLAN_TEAM if key.starts_with?("team")
          return SubscriptionRecord::PLAN_ENTERPRISE if key.starts_with?("enterprise")
        end
      end
      SubscriptionRecord::PLAN_FREE
    end

    private def stripe_post(path : String, params : Hash) : JSON::Any
      uri = URI.parse("#{STRIPE_API_BASE}#{path}")

      HTTP::Client.new(uri) do |client|
        client.basic_auth("", @@secret_key)

        body = build_form_body(params)
        response = client.post(path, headers: HTTP::Headers{
          "Content-Type" => "application/x-www-form-urlencoded",
        }, body: body)

        unless response.success?
          error_msg = JSON.parse(response.body)["error"]?.try(&.["message"]?.try(&.as_s)) || response.body
          raise Error.new("Stripe API error: #{error_msg}")
        end

        JSON.parse(response.body)
      end
    end

    private def stripe_delete(path : String) : JSON::Any
      uri = URI.parse("#{STRIPE_API_BASE}#{path}")

      HTTP::Client.new(uri) do |client|
        client.basic_auth("", @@secret_key)
        response = client.delete(path)

        unless response.success?
          error_msg = JSON.parse(response.body)["error"]?.try(&.["message"]?.try(&.as_s)) || response.body
          raise Error.new("Stripe API error: #{error_msg}")
        end

        JSON.parse(response.body)
      end
    end

    private def build_form_body(params : Hash, prefix : String = "") : String
      params.flat_map do |key, value|
        full_key = prefix.empty? ? key.to_s : "#{prefix}[#{key}]"
        case value
        when Hash
          build_form_body(value, full_key).split("&")
        when Array
          value.map_with_index do |item, index|
            if item.is_a?(Hash)
              build_form_body(item, "#{full_key}[#{index}]")
            else
              "#{full_key}[#{index}]=#{URI.encode_www_form(item.to_s)}"
            end
          end
        else
          ["#{full_key}=#{URI.encode_www_form(value.to_s)}"]
        end
      end.join("&")
    end

    private def secure_compare(a : String, b : String) : Bool
      return false if a.bytesize != b.bytesize

      result = 0
      a.bytes.zip(b.bytes) do |x, y|
        result |= x ^ y
      end
      result == 0
    end
  end
end
