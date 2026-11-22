module JoobQUI::Licensing
  class Billing
    def initialize(@ledger : BillingStore, @gateway : BillingGateway)
      if @ledger.is_a?(Ledger)
        @ledger.as(Ledger).identity_runtime.billing_refresh = ->(org : UUID) { refresh(org) }
      end
    end

    def refresh(org : UUID) : Bool
      # Bypass Stripe reconciliation when manual_override is active
      if @ledger.manual_override?(org)
        return @ledger.eligible?(org)
      end

      @ledger.reconcile(org) { |id| @gateway.subscription(id) }
      @ledger.eligible?(org)
    end

    # The plans sold through Checkout, by Stripe lookup key.
    def plans : Array(String)
      @gateway.plans.map(&.key)
    end

    # The tiers with a plan sold through Checkout; the others are sold by contact.
    def tiers : Array(String)
      @gateway.tiers
    end

    # Re-reads the Stripe evidence of subscriptions not verified for `age` (run by `Maintenance` every minute), so a
    # missed webhook cannot leave a cancelled or unpaid subscription active. Returns how many were read.
    def reconcile_stale(age : Time::Span = 6.hours, limit : Int32 = 20) : Int32
      ledger = @ledger.as?(Ledger) || return 0
      count = 0
      ledger.stale_subscriptions(age, limit).each do |org|
        begin
          refresh(org)
          count += 1
        rescue Failure
          # Stripe unavailable for this one: the next pass retries it. Codes only, never ids or amounts.
          Log.warn { "billing_reconcile_unavailable" }
        end
      end
      count
    end

    def checkout(actor : Actor, key : String, tier : String = "pro", interval : String? = nil) : String
      @ledger.admin(actor)
      raise Failure.new(422, "invalid_idempotency_key") unless /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(key)
      billing_interval = Interval.from_wire?(interval || default_interval(tier)) || raise Failure.new(422, "invalid_billing_interval")
      plan = Plan.for(Tier.parse(tier), billing_interval)
      raise Failure.new(422, "tier_not_self_serve") unless @gateway.plans.includes?(plan)
      raise Failure.new(409, "manual_override_active") if @ledger.manual_override?(actor.organization_id)
      # A running trial is licensed too, and buying a plan is how it continues.
      raise Failure.new(409, "subscription_already_active") if refresh(actor.organization_id) && !@ledger.trial?(actor.organization_id)
      customer = @ledger.customer(actor.organization_id) || @ledger.attach_customer(actor.organization_id, @gateway.customer(actor.organization_id))
      # One subscription per customer. A subscription that is not cancelled (unpaid beyond the grace, refunded, paused)
      # is settled or cancelled in the Stripe portal, not replaced: a second one would be billed beside it.
      raise Failure.new(409, "subscription_exists") if @gateway.open_subscription?(customer)
      if url = resume_or_clear(customer, plan)
        audit(actor, "billing.checkout", plan.key)
        return url
      end
      url = @gateway.checkout(customer, actor.organization_id, "#{@ledger.subscription_id(actor.organization_id) || "initial"}:#{key}", plan)
      audit(actor, "billing.checkout", plan.key)
      url
    end

    # One payable Checkout session per customer: a session already open for this plan is handed back (a second tab, a
    # second click), and one for another plan (monthly opened, then yearly) is expired, so two cannot both be paid.
    private def resume_or_clear(customer : String, plan : Plan) : String?
      resumed = nil.as(String?)
      @gateway.open_checkouts(customer).each do |open|
        if resumed.nil? && open.plan == plan.key && (url = open.url)
          resumed = url
        else
          @gateway.expire_checkout(open.id)
        end
      end
      resumed
    end

    # Enterprise is sold yearly only; every other tier defaults to monthly.
    private def default_interval(tier : String) : String
      tier.strip.downcase == "enterprise" ? "yearly" : "monthly"
    end

    # The row is written after the gateway answered, so a database error is logged and the administrator still gets the
    # address Stripe made (a retry of a checkout returns the same session through its idempotency key).
    private def audit(actor : Actor, action : String, detail : String) : Nil
      @ledger.record_billing(actor, action, detail)
    rescue ex : DB::Error
      Log.error(exception: ex) { "billing_audit_lost #{action}" }
    end

    def portal(actor : Actor) : String
      @ledger.admin(actor)
      customer = @ledger.customer(actor.organization_id) || raise Failure.new(404, "billing_account_not_found")
      url = @gateway.portal(customer)
      audit(actor, "billing.portal", "opened")
      url
    end

    def event(event : JSON::Any) : Nil
      id, type = event["id"].as_s, event["type"].as_s
      raise Failure.new(400, "invalid_stripe_event") unless /\Aevt_[A-Za-z0-9]{1,200}\z/.matches?(id)
      object = event["data"]["object"]
      return if @ledger.event_seen?(id)
      customer = nil.as(String?)
      subscription = nil.as(String?)
      if %w[customer.subscription.created customer.subscription.updated customer.subscription.deleted].includes?(type)
        customer, subscription = object["customer"].as_s, object["id"].as_s
      elsif %w[invoice.paid invoice.payment_failed].includes?(type)
        customer, subscription = object["customer"].as_s, object["subscription"]?.try(&.as_s?)
      elsif type == "checkout.session.completed"
        record_terms_consent(object)
      elsif type == "charge.dispute.created"
        customer = @gateway.customer_for_charge(object["charge"].as_s)
      elsif type == "charge.refunded" && object["refunded"]?.try(&.as_bool?) == true
        # A guest payment has no customer: nothing to reconcile, and an error would make Stripe retry it for ever.
        customer = object["customer"]?.try(&.as_s?)
      end
      # The store serializes canonical reads with other events and reconciliation
      # for the same customer. An older in-flight read cannot overwrite a newer one.
      @ledger.process_event(id, customer, subscription) { |target| @gateway.subscription(target) }
    rescue ex : Failure
      raise ex
    rescue ex : KeyError | TypeCastError | ArgumentError
      raise Failure.new(400, "invalid_stripe_event")
    end

    # A completed session whose Terms checkbox (`consent_collection`) was accepted is the customer's acceptance at Checkout,
    # under the Terms version the session was made with. A session without the consent records nothing: a notice is not an
    # acceptance. The licence is not touched: only the acceptance is written, once per organization and version.
    private def record_terms_consent(session : JSON::Any) : Nil
      return unless string_at(session, "consent", "terms_of_service") == "accepted"
      customer = string_at(session, "customer") || return
      version = string_at(session, "metadata", "joobqui_terms_version")
      return unless version && /\A[0-9A-Za-z._-]{1,40}\z/.matches?(version)
      email = string_at(session, "customer_details", "email").try(&.strip.downcase).presence
      @ledger.record_terms_acceptance(customer, version, email && email.bytesize <= 254 ? email : nil)
    end

    # The string at a path of JSON objects, nil when any step is missing or not an object.
    private def string_at(node : JSON::Any, *path : String) : String?
      path.each do |key|
        node = node.as_h?.try(&.[key]?) || return nil
      end
      node.as_s?
    end
  end
end
