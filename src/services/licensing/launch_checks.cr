module JoobQUI::Licensing
  # What must be in place before the portal takes real money. They apply once Stripe runs on a live key: a portal on a
  # test key, or without billing, starts as before. Each one would otherwise fail later and quietly: customers whose
  # Pro features lapse 8 days after they paid, or mail from a placeholder sender with no postal address.
  module LaunchChecks
    # The reasons `serve` must not start; empty when it may. Configuration names only, never values.
    def self.refusals(env) : Array(String)
      return [] of String unless live_billing?(env)
      reasons = [] of String
      begin
        reasons << "JOOBQ_PRO_LICENSE_SIGNING_KEY or JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE is not set: paying customers would get no Pro key" if ProSigningKey.resolve(env).nil?
      rescue ex : ProToken::Error
        reasons << "the Pro signing key is unusable (#{ex.message}): paying customers would get no Pro key"
      end
      if env["SMTP_HOST"]?.try(&.strip.presence).nil?
        reasons << "SMTP_HOST is not set: customers would get no verification, licence or billing mail"
      elsif env["SMTP_FROM"]?.try(&.strip.presence).nil?
        reasons << "SMTP_FROM is not set: it is the sender and the address every mail names for support"
      end
      reasons << "JOOBQUI_MAIL_POSTAL_ADDRESS is not set: the trial and licence mails must carry a postal address" if JoobQUI::ControlPlane::RecoveryMail.postal_address(env).nil?
      reasons
    end

    # Stripe is configured with a live key (its value or its `_FILE`).
    def self.live_billing?(env) : Bool
      key = env["JOOBQUI_STRIPE_SECRET_KEY"]?.try(&.strip.presence)
      if key.nil? && (file = env["JOOBQUI_STRIPE_SECRET_KEY_FILE"]?.try(&.strip.presence))
        key = (File.read(file).strip rescue nil)
      end
      !key.nil? && (key.starts_with?("sk_live_") || key.starts_with?("rk_live_"))
    end
  end
end
