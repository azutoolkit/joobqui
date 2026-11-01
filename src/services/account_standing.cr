module JoobQUI
  # Whether an account still is what its session cookie says: active, and with the same role. A cookie keeps the role it
  # was issued with and is ended by `SessionRevocations` when the account changes, but that write goes to Redis; if Redis
  # was down at that moment the cookie would live on with the old role until it expired. So the account's current state is
  # also consulted, remembered for `TTL` (so a busy account costs one query per 30 seconds), and forgotten at once by
  # whatever changes the account in this process. If the database cannot answer, the session is believed.
  module AccountStanding
    TTL = 30.seconds
    MAX = 5_000

    private record Standing, role : String, active : Bool

    @@cache = BoundedTtlCache(Int64, Standing).new(TTL, MAX)

    def self.current?(id : Int64?, role : String) : Bool
      return true unless id

      entry = @@cache.get?(id) || load(id) || return true
      entry.active && entry.role == role
    end

    def self.forget(id : Int64) : Nil
      @@cache.forget(id)
    end

    private def self.load(id : Int64) : Standing?
      account = AccountRecord.find(id)
      # No such row: preserve the existing fail-open behavior.
      return unless account

      @@cache.set(id, Standing.new(account.role, account.active))
    rescue ex
      JoobQUI.log.error { "Could not check an account's standing: #{Api.clean(ex.message.to_s, 200)}" }
      nil
    end
  end
end
