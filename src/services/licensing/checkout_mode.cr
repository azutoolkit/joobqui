module JoobQUI::Licensing
  # Whether the portal sells plans yet: `JOOBQUI_CHECKOUT_MODE` is `open` (the default) or `closed`.
  #
  # `closed` is for the time before launch: accounts can be made and the 14-day trial started, but
  # `POST /v1/licensing/checkout` answers `409 checkout_not_open` and the licensing status lists no plan to buy, whether
  # or not Stripe is configured. Existing subscriptions, their webhooks and the billing portal are untouched.
  module CheckoutMode
    ENV_NAME = "JOOBQUI_CHECKOUT_MODE"

    def self.open?(env = ENV) : Bool
      case value = env[ENV_NAME]?.try(&.strip.downcase.presence) || "open"
      when "open"   then true
      when "closed" then false
      else               raise ArgumentError.new("#{ENV_NAME} must be open or closed (got #{value.inspect})")
      end
    end
  end
end
