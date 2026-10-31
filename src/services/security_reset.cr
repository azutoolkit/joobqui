module JoobQUI
  # The one path for "this account's credentials can no longer be trusted": a password reset, an admin's or the command
  # line's removal of a second factor, and the linking of an account to a single sign-on identity. It revokes the API tokens
  # the account made (a token has no second step of its own, so one made before the reset would keep working for whoever
  # held it), ends the account's sessions (retried once), and drops the caches that remember its role and factor.
  module SecurityReset
    RETRY_AFTER = 300.milliseconds

    # How many tokens were revoked, and whether everything held: false when the tokens or the sessions could not be dealt
    # with (the reason is logged), so the caller can say the reset is incomplete.
    record Outcome, revoked_tokens : Int32, complete : Bool

    def self.run(account_id : Int64) : Outcome
      revoked, tokens_ok = revoke_tokens(account_id)
      AccountStanding.forget(account_id)
      MfaGate.forget(account_id)
      Outcome.new(revoked, end_sessions(account_id) && tokens_ok)
    end

    def self.revoke_tokens(account_id : Int64) : {Int32, Bool}
      count = JOOBQ_DB.exec_query do |db|
        db.exec("UPDATE tokens SET revoked_at = $2 WHERE created_by_account_id = $1 AND revoked_at IS NULL", account_id, Time.utc).rows_affected.to_i
      end
      {count, true}
    rescue ex
      JoobQUI.log.error { "Could not revoke the tokens of account #{account_id}: #{Api.clean(ex.message.to_s, 200)}" }
      {0, false}
    end

    private def self.end_sessions(account_id : Int64) : Bool
      2.times do |attempt|
        SessionRevocations.revoke_all(account_id)
        return true
      rescue ex : ::Redis::Error
        JoobQUI.log.error { "Could not end the sessions of account #{account_id} (attempt #{attempt + 1} of 2): #{Api.clean(ex.message.to_s, 200)}" }
        sleep RETRY_AFTER if attempt == 0
      end
      false
    end
  end
end
