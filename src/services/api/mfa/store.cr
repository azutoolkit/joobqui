module JoobQUI::Api::Mfa
  # What the database keeps about an account's second factor. `secret` is sealed (`SecretBox`, bound to the account), and
  # is there from the start of enrolment, while `enabled` is still false. `last_step` is the newest TOTP step accepted.
  record State, enabled : Bool, secret : String?, last_step : Int64?

  # Where the second factors live. Every change that must happen once is one conditional statement in the real store, so
  # two requests racing for it cannot both win.
  abstract class Store
    abstract def state(account_id : Int64) : State?
    # Keeps a new secret for an account that is not enrolled yet; false when it is enrolled (or gone).
    abstract def start_setup(account_id : Int64, sealed : String) : Bool
    # Turns the factor on if `sealed` is still the secret being enrolled, records the step that proved it, and replaces the
    # recovery codes with `hashes`; false when something else got there first.
    abstract def enable(account_id : Int64, sealed : String, step : Int64, hashes : Array(String)) : Bool
    # Records `step` as used, only if it is newer than the last one; false for a replay.
    abstract def claim_step(account_id : Int64, step : Int64) : Bool
    # The unused recovery codes, as hashes.
    abstract def recovery_hashes(account_id : Int64) : Array(String)
    # Uses up a recovery code; false when it is not there or already used (two requests with one code: one wins).
    abstract def consume_recovery(account_id : Int64, hash : String) : Bool
    # Swaps the unused and used recovery codes for new ones; false when the factor is not on.
    abstract def replace_recovery(account_id : Int64, hashes : Array(String)) : Bool
    # Removes the secret and the recovery codes and turns the factor off; false when there is no such account.
    abstract def disable(account_id : Int64) : Bool
  end

  # Keeps it in memory; for specs.
  class MemoryStore < Store
    private class Row
      property enabled = false
      property secret : String? = nil
      property last_step : Int64? = nil
      property codes = [] of {String, Bool} # hash, used
    end

    getter rows = {} of Int64 => Row
    getter lock = Sync::Mutex.new

    def add(account_id : Int64) : self
      @rows[account_id] ||= Row.new
      self
    end

    def state(account_id : Int64) : State?
      @lock.synchronize { @rows[account_id]?.try { |row| State.new(row.enabled, row.secret, row.last_step) } }
    end

    def start_setup(account_id : Int64, sealed : String) : Bool
      @lock.synchronize do
        row = @rows[account_id]? || return false
        return false if row.enabled

        row.secret = sealed
        true
      end
    end

    def enable(account_id : Int64, sealed : String, step : Int64, hashes : Array(String)) : Bool
      @lock.synchronize do
        row = @rows[account_id]? || return false
        return false if row.enabled || row.secret != sealed

        row.enabled = true
        row.last_step = step
        row.codes = hashes.map { |hash| {hash, false} }
        true
      end
    end

    def claim_step(account_id : Int64, step : Int64) : Bool
      @lock.synchronize do
        row = @rows[account_id]? || return false
        return false unless row.enabled
        return false if (last = row.last_step) && last >= step

        row.last_step = step
        true
      end
    end

    def recovery_hashes(account_id : Int64) : Array(String)
      @lock.synchronize { @rows[account_id]?.try { |row| row.codes.reject(&.[1]).map(&.[0]) } || [] of String }
    end

    def consume_recovery(account_id : Int64, hash : String) : Bool
      @lock.synchronize do
        row = @rows[account_id]? || return false
        index = row.codes.index { |code| code[0] == hash && !code[1] } || return false
        row.codes[index] = {hash, true}
        true
      end
    end

    def replace_recovery(account_id : Int64, hashes : Array(String)) : Bool
      @lock.synchronize do
        row = @rows[account_id]? || return false
        return false unless row.enabled

        row.codes = hashes.map { |hash| {hash, false} }
        true
      end
    end

    def disable(account_id : Int64) : Bool
      @lock.synchronize do
        row = @rows[account_id]? || return false
        row.enabled = false
        row.secret = nil
        row.last_step = nil
        row.codes = [] of {String, Bool}
        true
      end
    end
  end
end
