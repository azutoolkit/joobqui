module JoobQUI
  # Whether an account still is what its session cookie says: active, and with the same role. A cookie keeps the role it
  # was issued with and is ended by `SessionRevocations` when the account changes, but that write goes to Redis; if Redis
  # was down at that moment the cookie would live on with the old role until it expired. So the account's current state is
  # also consulted, remembered for `TTL` (so a busy account costs one query per 30 seconds), and forgotten at once by
  # whatever changes the account in this process. If the database cannot answer, the session is believed.
  module AccountStanding
    TTL = 30.seconds
    MAX = 5_000

    private record Entry, role : String, active : Bool, at : Time::Instant

    @@entries = {} of Int64 => Entry
    @@lock = Sync::Mutex.new

    def self.current?(id : Int64?, role : String) : Bool
      return true unless id

      entry = cached(id) || load(id) || return true
      entry.active && entry.role == role
    end

    def self.forget(id : Int64) : Nil
      @@lock.synchronize { @@entries.delete(id) }
    end

    private def self.cached(id : Int64) : Entry?
      @@lock.synchronize do
        entry = @@entries[id]?
        entry if entry && Time.instant - entry.at < TTL
      end
    end

    private def self.load(id : Int64) : Entry?
      found = JOOBQ_DB.exec_query { |db| db.query_one?("SELECT role, active FROM accounts WHERE id = $1", id) { |rs| {rs.read(String), rs.read(Bool)} } }
      # No such row (accounts are deactivated, not deleted): nothing to compare, so the session is believed.
      return unless found

      entry = Entry.new(found[0], found[1], Time.instant)
      @@lock.synchronize do
        @@entries.clear if @@entries.size >= MAX
        @@entries[id] = entry
      end
      entry
    rescue ex
      JoobQUI.log.error { "Could not check an account's standing: #{Api.clean(ex.message.to_s, 200)}" }
      nil
    end
  end
end
