module JoobQUI
  # Whether the account behind an API token still owes a second factor: its role is one of `JOOBQUI_MFA_REQUIRED_ROLES` and it
  # has not enrolled. A token has no second step of its own, so such a token must not work before the owner has enrolled
  # (otherwise a required role would be one stolen token away from not needing it). Remembered for `TTL` per account, so a
  # busy token costs one query per 30 seconds; the database failing raises, and the token authenticator then refuses the token.
  module MfaGate
    TTL = 30.seconds
    MAX = 5_000

    @@cache = BoundedTtlCache(Int64, Bool).new(TTL, MAX)

    def self.owes?(account_id : Int64, required : Array(Api::Role) = Api::Mfa::Service.required_from_env) : Bool
      return false if required.empty?

      cached = @@cache.get?(account_id)
      return cached unless cached.nil?

      account = AccountRecord.find(account_id)
      owes = !!account && !account.mfa_enabled && required.includes?(account.access)
      @@cache.set(account_id, owes)
    end

    def self.forget(account_id : Int64) : Nil
      @@cache.forget(account_id)
    end

    def self.clear : Nil
      @@cache.clear
    end
  end
end
