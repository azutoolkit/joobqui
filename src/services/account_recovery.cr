require "digest/sha256"

module JoobQUI
  # Forgotten passwords and unconfirmed email addresses. Each starts with a single-use token mailed as a link: Redis
  # keeps only a hash of it (`AccountTokens`), it expires, and it is never logged. Without SMTP (or
  # `JOOBQUI_PUBLIC_URL`, which the links are built from) nothing can be mailed: that is logged and nothing else
  # happens.
  class AccountRecovery
    # The token is unknown, used, expired, or no longer fits the account.
    class InvalidToken < Exception; end

    # The password was changed, but Redis could not be told to end the account's sessions, even after a retry: whoever
    # held a session opened with the old password may still be signed in. The person must ask for another reset.
    class SessionsNotEnded < Exception
      def initialize
        super("The password was changed, but the account's other sessions could not be ended")
      end
    end

    RESET        = "reset"
    VERIFY       = "verify"
    RESET_TTL    = 30.minutes
    VERIFY_TTL   = 24.hours
    RETRY_AFTER  = 300.milliseconds
    INVALID_LINK = "This link is not valid or has expired. Ask for a new one."

    Log = ::Log.for("joobqui.recovery")

    # `JOOBQUI_REQUIRE_EMAIL_VERIFICATION`: new accounts made by open sign-up stay inactive until their address is
    # confirmed. Off unless asked for; a value that is neither on nor off is reported and reads as off.
    def self.verification_required?(value : String? = ENV["JOOBQUI_REQUIRE_EMAIL_VERIFICATION"]?) : Bool
      case text = value.try(&.strip.downcase)
      when nil, "", "false", "0", "no", "off" then false
      when "true", "1", "yes", "on"           then true
      else
        Log.warn { "JOOBQUI_REQUIRE_EMAIL_VERIFICATION=#{text.inspect} is not true or false; email verification stays off" }
        false
      end
    end

    # Where the console lives, as people reach it (`JOOBQUI_PUBLIC_URL`, e.g. https://queues.example.com).
    def self.public_url : String?
      ENV["JOOBQUI_PUBLIC_URL"]?.try(&.strip.rstrip('/').presence)
    end

    def initialize(@tokens : AccountTokens = AccountTokens.new(JoobQ::RedisStore.instance.redis), @mailer : EmailService = EmailService.new)
    end

    # Mails a reset link to the active account with this email. Returns nothing whether or not there is one.
    def request_reset(email : String) : Nil
      account = AccountRecord.find_by(email: email.strip.downcase)
      return unless account && account.active

      token = @tokens.issue(RESET, "#{account.id}:#{fingerprint(account)}", RESET_TTL)
      deliver("password reset", account, "reset", token) { |link| @mailer.deliver_password_reset(account.email, account.username, link) }
    end

    # Sets the password the token's account asked for. The password is checked first, so a weak one can be fixed and
    # tried again with the same link. The token is used up before anything changes; if the change then fails for a
    # reason that is not the token's, the token is given back. Raises `SessionsNotEnded` when the password changed but
    # the account's sessions could not be ended (after one retry): the token stays used, and a new reset is needed.
    def reset_password(token : String, password : String) : Nil
      errors = AccountRecord.validate_password(password)
      raise AccountService::Error.new(errors.join(", ")) unless errors.empty?

      claim = @tokens.claim(RESET, token) || raise InvalidToken.new
      id = 0_i64
      begin
        text, _, print = claim.value.partition(':')
        account = AccountRecord.find_by(id: text.to_i64?) || raise InvalidToken.new
        # A password changed since the link was mailed (or an account switched off) makes the link worthless.
        raise InvalidToken.new unless account.active && print == fingerprint(account)

        id = account.id.not_nil!
        AccountService.new.update(id, {:password => password}, revoke_sessions: false)
      rescue ex : InvalidToken
        raise ex
      rescue ex
        @tokens.restore(RESET, token, claim)
        raise ex
      end
      end_sessions(id)
    end

    # Mails the link that confirms the account's address.
    def send_verification(account : AccountRecord) : Nil
      token = @tokens.issue(VERIFY, account.id.to_s, VERIFY_TTL)
      deliver("email verification", account, "verify", token) { |link| @mailer.deliver_email_verification(account.email, account.username, link) }
    end

    # Mails a new confirmation link to the account with this email, if it still waits for one. Returns nothing either way.
    def resend_verification(email : String) : Nil
      account = AccountRecord.find_by(email: email.strip.downcase)
      return unless account && !account.active && !account.email_verified

      send_verification(account)
    end

    # Activates the account whose address the token confirms, in one conditional statement: an account that was
    # confirmed already, or that an administrator switched off at any moment before this one, stays as it is.
    def verify_email(token : String) : Nil
      claim = @tokens.claim(VERIFY, token) || raise InvalidToken.new
      begin
        id = claim.value.to_i64? || raise InvalidToken.new
        changed = JOOBQ_DB.exec_query do |connection|
          connection.exec("UPDATE accounts SET active = TRUE, email_verified = TRUE, updated_at = $2 WHERE id = $1 AND NOT email_verified AND NOT active", id, Time.utc).rows_affected
        end
        raise InvalidToken.new if changed == 0

        AccountStanding.forget(id)
      rescue ex : InvalidToken
        raise ex
      rescue ex
        @tokens.restore(VERIFY, token, claim)
        raise ex
      end
    end

    # Ends every session the account had, retried once; `SessionsNotEnded` when Redis still does not answer.
    private def end_sessions(id : Int64) : Nil
      2.times do |attempt|
        SessionRevocations.revoke_all(id)
        return
      rescue ex : Redis::Error
        Log.error { "Could not end the sessions of account #{id} after a password reset (attempt #{attempt + 1} of 2): #{Api.clean(ex.message.to_s, 200)}" }
        sleep RETRY_AFTER if attempt == 0
      end
      raise SessionsNotEnded.new
    end

    # Hands the link to the mailer, or logs that no mail went out. Neither the link nor the token is logged.
    private def deliver(what : String, account : AccountRecord, page : String, token : String, & : String ->) : Nil
      base = self.class.public_url
      unless @mailer.configured? && base
        Log.warn { "No email was sent for the #{what} of account #{account.id}: #{@mailer.configured? ? "JOOBQUI_PUBLIC_URL is not set" : "SMTP is not configured"}" }
        return
      end

      yield "#{base}/ui/#{page}#token=#{token}"
      Log.info { "Sent the #{what} email for account #{account.id}" }
    rescue ex
      Log.error(exception: ex) { "The #{what} email for account #{account.id} could not be sent" }
    end

    # Ties a reset token to the password it was issued against.
    private def fingerprint(account : AccountRecord) : String
      Digest::SHA256.hexdigest(account.password_hash)[0, 16]
    end
  end
end
