require "http/client"
require "openssl/hmac"
require "crypto/subtle"
require "./contracts"

module JoobQUI::Licensing
  abstract class BillingHTTP
    abstract def call(method : String, path : String, params : URI::Params, key : String? = nil) : JSON::Any
  end

  class StripeHTTP < BillingHTTP
    API_VERSION = "2024-06-20" # Pinned response shape; review before changing.
    @slots = ::Channel(Nil).new(8)

    def initialize(@secret : String)
      raise Failure.new(503, "stripe_not_configured") unless @secret.starts_with?("sk_") || @secret.starts_with?("rk_")
      8.times { @slots.send(nil) }
    end

    def inspect(io : IO) : Nil
      io << "Licensing::StripeHTTP([redacted])"
    end

    def call(method : String, path : String, params : URI::Params, key : String? = nil) : JSON::Any
      acquired = false
      select
      when @slots.receive
        acquired = true
      when timeout(1.second)
        raise Failure.new(503, "billing_busy")
      end
      client = HTTP::Client.new(URI.parse("https://api.stripe.com"))
      client.connect_timeout = 3.seconds
      client.read_timeout = 5.seconds
      client.write_timeout = 5.seconds
      headers = HTTP::Headers{"Authorization" => "Bearer #{@secret}", "Stripe-Version" => API_VERSION, "Content-Type" => "application/x-www-form-urlencoded"}
      headers["Idempotency-Key"] = key if key
      uri = method == "GET" ? "#{path}?#{params}" : path
      result = nil.as(JSON::Any?)
      finished = ::Channel(Nil).new(1)
      expired = false
      spawn do
        select
        when finished.receive
        when timeout(8.seconds)
          expired = true
          client.close
        end
      end
      client.exec(method, uri, headers, method == "GET" ? nil : params.to_s) do |response|
        text = IO::Memory.new
        IO.copy(response.body_io, text, 262145)
        raise Failure.new(503, "billing_unavailable") unless response.status_code.in?(200..299) && text.size <= 262144
        result = JSON.parse(text.to_s)
      end
      raise Failure.new(503, "remote_deadline_exceeded") if expired
      result.not_nil!
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "billing_unavailable")
    ensure
      finished.try(&.send(nil))
      client.try(&.close)
      @slots.send(nil) if acquired
    end
  end

  class StripeGateway < BillingGateway
    def initialize(@http : BillingHTTP, @price : String, public_origin : String, @live : Bool = true)
      @origin = Licensing.origin(public_origin)
      raise Failure.new(503, "stripe_price_required") unless /\Aprice_[A-Za-z0-9]{1,200}\z/.matches?(@price)
    end

    def customer(organization_id : UUID) : String
      result = @http.call("POST", "/v1/customers", URI::Params{"metadata[joobqui_organization]" => organization_id.to_s}, "joobqui-customer:#{organization_id}")
      stripe_id(result["id"].as_s, "cus_")
    end

    def checkout(customer_id : String, organization_id : UUID, key : String) : String
      params = URI::Params{"customer" => stripe_id(customer_id, "cus_"), "mode" => "subscription", "line_items[0][price]" => @price, "line_items[0][quantity]" => "1", "payment_method_types[0]" => "card", "success_url" => "#{@origin}/ui/licensing?checkout=complete", "cancel_url" => "#{@origin}/ui/licensing", "subscription_data[metadata][joobqui_organization]" => organization_id.to_s}
      result = @http.call("POST", "/v1/checkout/sessions", params, "joobqui-checkout:#{organization_id}:#{key}:#{@price}")
      hosted_url(result["url"].as_s, "checkout.stripe.com")
    end

    def portal(customer_id : String) : String
      result = @http.call("POST", "/v1/billing_portal/sessions", URI::Params{"customer" => stripe_id(customer_id, "cus_"), "return_url" => "#{@origin}/ui/licensing"})
      hosted_url(result["url"].as_s, "billing.stripe.com")
    end

    def subscription(id : String) : Subscription
      id = stripe_id(id, "sub_")
      value = @http.call("GET", "/v1/subscriptions/#{id}", URI::Params{"expand[]" => "latest_invoice.charge"})
      customer = stripe_id(value["customer"].as_s, "cus_")
      state = value["status"].as_s
      until_time = Time.unix(value["current_period_end"].as_i64)
      eligible = false
      if invoice = value["latest_invoice"]?.try(&.as_h?)
        if charge = invoice["charge"]?.try(&.as_h?)
          items = value["items"]["data"].as_a
          paid_lines = invoice["lines"]?.try(&.["data"].as_a?) || [] of JSON::Any
          paid_period = paid_lines.any? { |line| (line["period"]?.try { |period| period["end"]?.try(&.as_i64?) } || 0_i64) >= until_time.to_unix }
          eligible = state == "active" && value["livemode"].as_bool == @live && invoice["paid"]?.try(&.as_bool?) == true && invoice["status"]?.try(&.as_s?) == "paid" && (invoice["amount_paid"]?.try(&.as_i64?) || 0) > 0 && charge["paid"]?.try(&.as_bool?) == true && charge["refunded"]?.try(&.as_bool?) == false && charge["disputed"]?.try(&.as_bool?) == false && items.size == 1 && items[0]["price"]["id"].as_s == @price && items[0]["quantity"].as_i == 1 && paid_period
        end
      end
      Subscription.new(customer, id, state, until_time, eligible)
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "billing_evidence_unavailable")
    end

    def customer_for_charge(id : String) : String
      value = @http.call("GET", "/v1/charges/#{stripe_id(id, "ch_")}", URI::Params.new)
      stripe_id(value["customer"].as_s, "cus_")
    end

    private def stripe_id(id : String, prefix : String) : String
      raise Failure.new(422, "invalid_billing_reference") unless id.starts_with?(prefix) && /\A[A-Za-z0-9_]{5,210}\z/.matches?(id)
      id
    end

    private def hosted_url(value : String, host : String) : String
      uri = URI.parse(value)
      raise Failure.new(503, "billing_redirect_invalid") unless uri.scheme == "https" && uri.host == host && uri.user.nil? && uri.password.nil?
      value
    end
  end

  class StripeSignature
    def initialize(@secret : String, @clock : -> Time = -> { Time.utc })
      raise Failure.new(503, "stripe_webhook_not_configured") if @secret.bytesize < 20
    end

    def inspect(io : IO) : Nil
      io << "Licensing::StripeSignature([redacted])"
    end

    def verify(body : String, signature : String) : JSON::Any
      raise Failure.new(400, "invalid_stripe_signature") if body.bytesize > 65536 || signature.bytesize > 2048
      parts = signature.split(',').map(&.split('=', 2))
      times = parts.select { |p| p.size == 2 && p[0] == "t" }
      raise Failure.new(400, "invalid_stripe_signature") unless times.size == 1
      stamp = times[0][1].to_i64?
      raise Failure.new(400, "invalid_stripe_signature") unless stamp && stamp >= @clock.call.to_unix - 300 && stamp <= @clock.call.to_unix + 300
      expected = OpenSSL::HMAC.hexdigest(:sha256, @secret, "#{stamp}.#{body}")
      valid = parts.any? { |p| p.size == 2 && p[0] == "v1" && p[1].bytesize == 64 && Crypto::Subtle.constant_time_compare(p[1], expected) }
      raise Failure.new(400, "invalid_stripe_signature") unless valid
      JSON.parse(body)
    rescue JSON::ParseException | ArgumentError
      raise Failure.new(400, "invalid_stripe_event")
    end
  end
end
