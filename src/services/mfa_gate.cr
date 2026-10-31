module JoobQUI
  # Whether the account behind an API token still owes a second factor: its role is one of `JOOBQUI_MFA_REQUIRED_ROLES` and it
  # has not enrolled. A token has no second step of its own, so such a token must not work before the owner has enrolled
  # (otherwise a required role would be one stolen token away from not needing it). Remembered for `TTL` per account, so a
  # busy token costs one query per 30 seconds; the database failing raises, and the token authenticator then refuses the token.
  module MfaGate
    TTL = 30.seconds
    MAX = 5_000

    private record Entry, owes : Bool, at : Time::Instant

    @@entries = {} of Int64 => Entry
    @@lock = Sync::Mutex.new

    def self.owes?(account_id : Int64, required : Array(Api::Role) = Api::Mfa::Service.required_from_env) : Bool
      return false if required.empty?

      cached = @@lock.synchronize { @@entries[account_id]?.try { |entry| entry if Time.instant - entry.at < TTL } }
      return cached.owes if cached

      account = AccountRecord.find(account_id)
      owes = !!account && !account.mfa_enabled && required.includes?(account.access)
      @@lock.synchronize do
        @@entries.clear if @@entries.size >= MAX
        @@entries[account_id] = Entry.new(owes, Time.instant)
      end
      owes
    end

    def self.forget(account_id : Int64) : Nil
      @@lock.synchronize { @@entries.delete(account_id) }
    end

    def self.clear : Nil
      @@lock.synchronize { @@entries.clear }
    end
  end
end
