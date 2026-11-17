module JoobQUI
  # Forgotten passwords and unconfirmed email addresses. Each starts with a single-use token mailed as a link: Redis
  # keeps only a hash of it (`AccountTokens`), it expires, and it is never logged. Without SMTP (or
  # `JOOBQUI_PUBLIC_URL`, which the links are built from) nothing can be mailed: that is logged and nothing else
  # happens.
  class AccountRecovery
    # The token is unknown, used, expired, or no longer fits the account.
    class InvalidToken < Exception; end

    # The password given with a verification link is not the one the account was made with.
    class WrongPassword < Exception; end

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

    # Mails a reset link to the account with this email that can use one: an active account, or one still waiting for
    # its address to be confirmed (the link proves the inbox, so using it confirms the address too). An account an
    # administrator switched off gets none. Returns nothing whether or not there is one.
    def request_reset(email : String) : Nil
      account = AccountRecord.find_by(email: email.strip.downcase)
      return unless account && resettable?(account)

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
        raise InvalidToken.new unless resettable?(account) && print == fingerprint(account)

        id = account.id.not_nil!
        pending = !account.email_verified
        AccountService.new.update(id, {:password => password}, revoke_sessions: false)
        confirm_address(id) if pending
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
    # The link only completes with the password the account was made with: an address someone else signed up with has a
    # password its owner does not know, so following the mailed link hands that person nothing (a wrong password gives
    # the link back; a forgotten one is replaced through a reset, which also confirms the address).
    def verify_email(token : String, password : String) : Nil
      claim = @tokens.claim(VERIFY, token) || raise InvalidToken.new
      begin
        id = claim.value.to_i64? || raise InvalidToken.new
        account = AccountRecord.find_by(id: id) || raise InvalidToken.new
        raise WrongPassword.new unless password_matches?(account, password)
        changed = AccountRecord.update_by(
          {:id => id, :email_verified => false, :active => false} of Symbol => DB::Any,
          {:active => true, :email_verified => true, :updated_at => Time.utc} of Symbol => DB::Any).rows_affected
        raise InvalidToken.new if changed == 0

        AccountStanding.forget(id)
      rescue ex : InvalidToken
        raise ex
      rescue ex
        @tokens.restore(VERIFY, token, claim)
        raise ex
      end
    end

    # Active, or never confirmed (and so not yet active); not one an administrator switched off.
    private def resettable?(account : AccountRecord) : Bool
      account.active || !account.email_verified
    end

    # bcrypt refuses a password over 72 bytes (and a hash it cannot read): neither is the account's password.
    private def password_matches?(account : AccountRecord, password : String) : Bool
      account.authenticate(password)
    rescue Crypto::Bcrypt::Error
      false
    end

    # A reset link was mailed to the address, so using it confirms the address and lets the account in.
    private def confirm_address(id : Int64) : Nil
      AccountRecord.update_by(
        {:id => id, :email_verified => false, :active => false} of Symbol => DB::Any,
        {:active => true, :email_verified => true, :updated_at => Time.utc} of Symbol => DB::Any)
      AccountStanding.forget(id)
    end

    # The common security reset: the account's tokens revoked and its sessions ended (retried once). `SessionsNotEnded`
    # when either could not be done.
    private def end_sessions(id : Int64) : Nil
      raise SessionsNotEnded.new unless SecurityReset.run(id).complete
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
