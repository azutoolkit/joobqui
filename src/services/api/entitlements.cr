module JoobQUI::Api
  # 402 Payment Required: the call needs something the licence's plan does not include (`audit_export`, `sso`).
  # `Api::Entitlements.require!` raises it; the code names the feature (`audit_export_upgrade_required`).
  class PlanUpgradeRequired < Azu::Response::Error
    include ClientMessage

    def initialize(feature : String)
      super("Payment Required", HTTP::Status::PAYMENT_REQUIRED, [] of String, code: "#{feature}_upgrade_required", detail: "This feature is not included in this deployment's plan. See the plans at https://app.joobq.io")
    end
  end

  # What the licence lets this server do beyond Core. The API library on its own (and its specs) has no licence and
  # allows everything; the self-hosted server installs `check` from the licence it verified, so a plan's features are
  # enabled or disabled by what the licence says.
  module Entitlements
    # Feature names; `Licensing::Feature` declares the same ones for the licence (a spec keeps them equal).
    AUDIT_EXPORT = "audit_export"

    # The plan in force as the console reads it (`GET /capabilities`, `plan`): what the licence says now, so the console
    # can enable or disable its controls and explain a lapse.
    struct Plan
      include JSON::Serializable

      getter tier : String
      getter features : Array(String)
      getter sso : Bool
      # Console accounts the plan allows (0 is unlimited).
      getter max_users : Int32
      getter status : String
      # The licence lapsed and the server is at Community.
      getter lapsed : Bool
      getter grace_until : String?

      def initialize(@tier : String, @features : Array(String), @sso : Bool, @max_users : Int32, @status : String, @lapsed : Bool, @grace_until : String? = nil)
      end
    end

    class_property check : Proc(String, Bool)? = nil
    class_property plan : Proc(Plan)? = nil

    def self.current_plan : Plan?
      self.plan.try(&.call)
    end

    def self.allows?(feature : String) : Bool
      (check = self.check) ? check.call(feature) : true
    end

    def self.require!(feature : String) : Nil
      raise PlanUpgradeRequired.new(feature) unless allows?(feature)
    end
  end
end
