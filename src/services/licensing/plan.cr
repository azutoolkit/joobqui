module JoobQUI::Licensing
  enum Interval
    Monthly
    Yearly

    def wire : String
      to_s.downcase
    end

    def self.from_wire?(text : String) : Interval?
      case text.strip.downcase
      when "monthly" then Monthly
      when "yearly"  then Yearly
      end
    end
  end

  # A sellable Stripe price, named by its lookup key (`pro_monthly`, ...). A base plan carries a tier; an add-on
  # (an extra deployment) rides on the subscription of the tier it extends and never grants access by itself.
  # Keys are matched exactly (Stripe lookup keys are case-sensitive), unlike `Tier.from_wire?`.
  record Plan, key : String, tier : Tier, interval : Interval, add_on : Bool do
    BASE = {
      "pro_monthly"       => new("pro_monthly", Tier::Pro, Interval::Monthly, false),
      "pro_yearly"        => new("pro_yearly", Tier::Pro, Interval::Yearly, false),
      "enterprise_yearly" => new("enterprise_yearly", Tier::Enterprise, Interval::Yearly, false),
    }
    ADD_ONS = {
      "pro_extra_deployment_monthly" => new("pro_extra_deployment_monthly", Tier::Pro, Interval::Monthly, true),
      "pro_extra_deployment_yearly"  => new("pro_extra_deployment_yearly", Tier::Pro, Interval::Yearly, true),
    }
    # The retired Starter and Team prices: a subscription still on one keeps its licence (as Pro) until it is moved to a
    # current price, but they are never sold.
    LEGACY = {
      "legacy_starter" => new("legacy_starter", Tier::Pro, Interval::Monthly, false),
      "legacy_team"    => new("legacy_team", Tier::Pro, Interval::Monthly, false),
    }
    KEYS = BASE.keys + ADD_ONS.keys

    def self.parse?(key : String) : Plan?
      BASE[key]? || ADD_ONS[key]? || LEGACY[key]?
    end

    def self.parse(key : String) : Plan
      parse?(key) || raise Failure.new(422, "invalid_license_plan")
    end

    # The base plan sold for a tier and a billing interval.
    def self.for(tier : Tier, interval : Interval) : Plan
      BASE.each_value.find { |plan| plan.tier == tier && plan.interval == interval } || raise Failure.new(422, "invalid_license_plan")
    end

    # The extra-deployment price that rides on this base plan, if the tier sells one.
    def add_on_plan : Plan?
      return nil if add_on?
      ADD_ONS.each_value.find { |plan| plan.tier == tier && plan.interval == interval }
    end

    def add_on? : Bool
      add_on
    end
  end
end
