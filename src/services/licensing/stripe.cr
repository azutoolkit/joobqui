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
    @prices : Hash(String, String)

    # `prices` maps a plan key (`pro_monthly`, ... see `Plan`) to its Stripe price id. Only base plans with a price
    # are sold through Checkout; an add-on price is known so a subscription carrying one is recognised.
    # `hosted_domain` is the account's Stripe custom domain (`pay.example.com`): Checkout and the customer portal then
    # answer with that host instead of `checkout.stripe.com` / `billing.stripe.com`, and only it is accepted besides them.
    # `terms_consent` asks Checkout for the Terms of Service checkbox (`consent_collection`): Stripe refuses to create the
    # session until the Terms URL is set in its Dashboard (Settings > Public details), so it is a switch, off by default.
    def initialize(@http : BillingHTTP, prices : Hash(String, String), public_origin : String, @live : Bool = true, @hosted_domain : String? = nil, @terms_consent : Bool = false)
      @origin = Licensing.origin(public_origin)
      prices.each do |key, price_id|
        Plan.parse(key)
        raise Failure.new(503, "stripe_price_required") unless /\Aprice_[A-Za-z0-9]{1,200}\z/.matches?(price_id)
      end
      raise Failure.new(503, "stripe_price_required") unless Plan::BASE.keys.any? { |key| prices.has_key?(key) }
      raise Failure.new(503, "stripe_prices_not_distinct") unless prices.values.uniq.size == prices.size
      @prices = prices
    end

    def plans : Array(Plan)
      Plan::BASE.values.select { |plan| plan.tier.self_serve? && @prices.has_key?(plan.key) }
    end

    # Stripe's statuses of a subscription that still bills or may bill again. `incomplete` is left out: its first
    # payment failed and Stripe expires it within a day.
    OPEN_SUBSCRIPTION = %w[active past_due unpaid trialing paused]

    def open_subscription?(customer_id : String) : Bool
      list = @http.call("GET", "/v1/subscriptions", URI::Params{"customer" => stripe_id(customer_id, "cus_"), "limit" => "20"})
      return true if list["has_more"]?.try(&.as_bool?) == true # more than a page of them: certainly not none
      (list["data"]?.try(&.as_a?) || [] of JSON::Any).any? { |sub| OPEN_SUBSCRIPTION.includes?(sub["status"]?.try(&.as_s?)) }
    end

    def open_checkouts(customer_id : String) : Array(OpenCheckout)
      list = @http.call("GET", "/v1/checkout/sessions", URI::Params{"customer" => stripe_id(customer_id, "cus_"), "status" => "open", "limit" => "20"})
      (list["data"]?.try(&.as_a?) || [] of JSON::Any).compact_map do |session|
        id = session["id"]?.try(&.as_s?) || next
        url = session["url"]?.try(&.as_s?).try { |value| hosted_url(value, "checkout.stripe.com") rescue nil }
        OpenCheckout.new(id, session["metadata"]?.try(&.["joobqui_plan"]?.try(&.as_s?)), url)
      end
    end

    def expire_checkout(id : String) : Nil
      @http.call("POST", "/v1/checkout/sessions/#{stripe_id(id, "cs_")}/expire", URI::Params.new)
    end

    def price_for(plan : Plan) : String
      @prices[plan.key]? || raise Failure.new(422, "tier_not_self_serve")
    end

    def plan_for_price(price_id : String) : Plan?
      @prices.each do |key, pid|
        return Plan.parse(key) if pid == price_id
      end
      nil
    end

    def tier_for_price(price_id : String) : String?
      plan_for_price(price_id).try(&.tier.wire)
    end

    # A price that licenses a subscription on its own: a base plan's. An add-on price never does.
    def valid_price?(price_id : String) : Bool
      plan_for_price(price_id).try { |plan| !plan.add_on? } || false
    end

    def customer(organization_id : UUID) : String
      result = @http.call("POST", "/v1/customers", URI::Params{"metadata[joobqui_organization]" => organization_id.to_s}, "joobqui-customer:#{organization_id}")
      stripe_id(result["id"].as_s, "cus_")
    end

    def checkout(customer_id : String, organization_id : UUID, key : String, plan : Plan) : String
      price = price_for(plan)
      params = URI::Params{
        "customer"                                           => stripe_id(customer_id, "cus_"),
        "mode"                                               => "subscription",
        "line_items[0][price]"                               => price,
        "line_items[0][quantity]"                            => "1",
        "payment_method_types[0]"                            => "card",
        "automatic_tax[enabled]"                             => "true",
        "billing_address_collection"                         => "required",
        "customer_update[address]"                           => "auto",
        "customer_update[name]"                              => "auto",
        "tax_id_collection[enabled]"                         => "true",
        "allow_promotion_codes"                              => "false",
        "success_url"                                        => "#{@origin}/ui/licensing?checkout=complete&session_id={CHECKOUT_SESSION_ID}",
        "cancel_url"                                         => "#{@origin}/ui/licensing",
        "metadata[joobqui_plan]"                             => plan.key,
        "subscription_data[metadata][joobqui_organization]"  => organization_id.to_s,
        "subscription_data[metadata][joobqui_tier]"          => plan.tier.wire,
        "subscription_data[metadata][joobqui_plan]"          => plan.key,
        "subscription_data[metadata][joobqui_terms_version]" => ControlPlane::TERMS_VERSION,
        "metadata[joobqui_terms_version]"                    => ControlPlane::TERMS_VERSION,
      }
      params["consent_collection[terms_of_service]"] = "required" if @terms_consent
      # The Terms version and the consent switch are in the key: a session made under other terms is another session, and
      # Stripe refuses a key reused with other parameters.
      idempotency = "joobqui-checkout:#{organization_id}:#{key}:#{plan.key}:#{price}:#{ControlPlane::TERMS_VERSION}:#{@terms_consent ? "consent" : "notice"}"
      result = @http.call("POST", "/v1/checkout/sessions", params, idempotency)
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
      period_start = value["current_period_start"]?.try(&.as_i64?).try { |t| Time.unix(t) }
      eligible = false
      in_arrears = false
      renewing = false
      # Pro, the plan with the fewest deployments, for evidence that licenses nothing (the ledger still stores its tier
      # and limits); a licensed item sets the tier below.
      tier = "pro"
      licensed = licensed_item(value["items"]?)

      if invoice = value["latest_invoice"]?.try(&.as_h?)
        if charge = invoice["charge"]?.try(&.as_h?)
          paid_lines = invoice["lines"]?.try(&.["data"].as_a?) || [] of JSON::Any
          # The plan the paid invoice covers for this period (an add-on's line does not count). The licence follows it, not
          # the subscription's current item: a plan switch keeps the period and the paid invoice, so the item can name a
          # dearer plan than the one that was paid for.
          paid_price = paid_lines.compact_map do |line|
            next unless (line["period"]?.try { |period| period["end"]?.try(&.as_i64?) } || 0_i64) >= until_time.to_unix
            line["price"]?.try(&.["id"]?.try(&.as_s?)).try { |id| id if valid_price?(id) }
          end.first?
          if licensed
            paid_period = !paid_price.nil? && paid_price == licensed["price"]["id"].as_s
            tier = tier_for_price(paid_price || licensed["price"]["id"].as_s) || tier
            eligible = state == "active" &&
                       value["livemode"].as_bool == @live &&
                       invoice["paid"]?.try(&.as_bool?) == true &&
                       invoice["status"]?.try(&.as_s?) == "paid" &&
                       (invoice["amount_paid"]?.try(&.as_i64?) || 0) > 0 &&
                       charge["paid"]?.try(&.as_bool?) == true &&
                       charge["refunded"]?.try(&.as_bool?) == false &&
                       charge["disputed"]?.try(&.as_bool?) == false &&
                       paid_period
            # (The tier of this arrears path and of the renewing one below comes from the current item; the ledger grants
            # grace and the renewal margin only to a row that is already active on this subscription, which a plan switch's
            # own update event ends, so a switch cannot reach the dearer limits through them.)
            # A renewal that failed: the subscription is past_due, nothing was refunded or disputed. The ledger may
            # keep access for the grace period (JOOBQUI_BILLING_GRACE_DAYS) counted from the period start.
            in_arrears = state == "past_due" &&
                         value["livemode"].as_bool == @live &&
                         charge["refunded"]?.try(&.as_bool?) != true &&
                         charge["disputed"]?.try(&.as_bool?) != true
          end
        elsif licensed && state == "past_due" && value["livemode"].as_bool == @live
          # The failed renewal invoice may carry no charge at all (no payment method could be attempted).
          tier = tier_for_price(licensed["price"]["id"].as_s) || tier
          in_arrears = true
        elsif licensed && settled_from_credit?(invoice)
          # Paid without a charge: the customer's credit balance (a credit note, a proration from a plan change)
          # covered the whole invoice. It is paid evidence for the period its lines cover, like a charged one. There is
          # no charge to refund or dispute.
          credited = (invoice["lines"]?.try(&.["data"].as_a?) || [] of JSON::Any).compact_map do |line|
            next unless (line["period"]?.try { |period| period["end"]?.try(&.as_i64?) } || 0_i64) >= until_time.to_unix
            line["price"]?.try(&.["id"]?.try(&.as_s?)).try { |id| id if valid_price?(id) }
          end.first?
          if credited && credited == licensed["price"]["id"].as_s
            tier = tier_for_price(credited) || tier
            eligible = state == "active" && value["livemode"].as_bool == @live
          end
        end
      end
      # A renewal Stripe has not charged yet: the subscription is still active and its newest invoice is a draft or
      # open, so nothing is paid for the new period and nothing has failed. The ledger keeps access for a short margin
      # from the period start (`Ledger::RENEWAL_MARGIN`); a failed charge turns the subscription past_due (arrears).
      if licensed && !eligible && !in_arrears && state == "active" && value["livemode"].as_bool == @live &&
         (pending = value["latest_invoice"]?.try(&.as_h?)) && {"draft", "open"}.includes?(pending["status"]?.try(&.as_s?)) &&
         pending["paid"]?.try(&.as_bool?) != true
        tier = tier_for_price(licensed["price"]["id"].as_s) || tier
        renewing = true
      end
      # Every item but the licensed base plan is an add-on (`licensed_item`).
      add_ons = licensed ? value["items"]["data"].as_a.sum(&.["quantity"].as_i64.to_i32) - 1 : 0
      Subscription.new(customer, id, state, until_time, eligible, tier, in_arrears ? period_start : nil, renewing ? period_start : nil, add_ons)
    rescue ex : Failure
      raise ex
    rescue
      raise Failure.new(503, "billing_evidence_unavailable")
    end

    # An invoice with no charge that Stripe marks paid because credit covered it: it billed something (`total` above
    # zero) and nothing was left to collect. An invoice for nothing (a 100% discount, a zero-price item) is not this:
    # it licenses nothing.
    private def settled_from_credit?(invoice : Hash(String, JSON::Any)) : Bool
      invoice["paid"]?.try(&.as_bool?) == true &&
        invoice["status"]?.try(&.as_s?) == "paid" &&
        (invoice["total"]?.try(&.as_i64?) || 0_i64) > 0 &&
        invoice["amount_due"]?.try(&.as_i64?) == 0_i64 &&
        (invoice["amount_paid"]?.try(&.as_i64?) || 0_i64) == 0
    end

    def customer_for_charge(id : String) : String
      value = @http.call("GET", "/v1/charges/#{stripe_id(id, "ch_")}", URI::Params.new)
      stripe_id(value["customer"].as_s, "cus_")
    end

    # The item that licenses a subscription: exactly one base-plan item at quantity 1, and every other item a known
    # extra-deployment add-on of the same billing interval at a quantity of 1 to 100 (Stripe bills all items of a
    # subscription on one interval). Anything else licenses nothing: an unknown price, a second base plan, a malformed
    # item, or a list Stripe did not send whole (`has_more`).
    private def licensed_item(list : JSON::Any?) : JSON::Any?
      return nil if list.nil? || list["has_more"]?.try(&.as_bool?) == true
      items = list["data"]?.try(&.as_a?) || return nil
      entries = items.map do |item|
        price_id = item["price"]?.try(&.["id"]?.try(&.as_s?))
        quantity = item["quantity"]?.try(&.as_i64?)
        return nil unless price_id && quantity
        {item, plan_for_price(price_id), quantity}
      end
      bases = entries.select { |entry| entry[1].try { |plan| !plan.add_on? } }
      return nil unless bases.size == 1 && bases[0][2] == 1
      base_plan = bases[0][1].not_nil!
      extras = entries - bases
      return nil unless extras.all? { |entry| entry[1].try { |plan| plan.add_on? && plan.interval == base_plan.interval } == true && (1_i64..100_i64).includes?(entry[2]) }
      bases[0][0]
    end

    private def stripe_id(id : String, prefix : String) : String
      raise Failure.new(422, "invalid_billing_reference") unless id.starts_with?(prefix) && /\A[A-Za-z0-9_]{5,210}\z/.matches?(id)
      id
    end

    private def hosted_url(value : String, host : String) : String
      uri = URI.parse(value)
      allowed = uri.host == host || (!@hosted_domain.nil? && uri.host == @hosted_domain)
      standard_port = uri.port.nil? || uri.port == 443
      raise Failure.new(503, "billing_redirect_invalid") unless uri.scheme == "https" && allowed && standard_port && uri.user.nil? && uri.password.nil?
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
