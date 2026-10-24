module JoobQUI
  class UserSession < Session::Base
    DEFAULT_SIZE = 64

    property username : String? = ""
    getter user_id : Int64? = nil
    # When this browser proved who it is (unix ms); 0 for cookies from before it was recorded.
    getter signed_in_at : Int64 = 0_i64
    property email : String = ""
    # What the account may do (`viewer`, `operator` or `admin`), as of sign-in; a role change ends the session.
    property role : String = "viewer"
    # Set when the account must have a second factor (`JOOBQUI_MFA_REQUIRED_ROLES`) and has none yet: the session may only
    # set one up (`Api::Handler::ENROLMENT`).
    property mfa_enrolling : Bool = false

    def user_id=(id : Int64?) : Int64?
      @signed_in_at = id ? Time.utc.to_unix_ms : 0_i64
      @user_id = id
    end

    # For a sign-in right after the account's sessions were ended (a role change): the session counts as begun after `ms`, so
    # the ending does not take it too (`SessionRevocations` compares in milliseconds).
    def signed_in_after(ms : Int64) : Nil
      @signed_in_at = ms + 1 if @signed_in_at <= ms
    end

    def authenticated? : Bool
      !user_id.nil?
    end

    def gravatar_url(size : Int32 = DEFAULT_SIZE)
      if email.size > 0 && size > 0
        gravatar = Digest::MD5.hexdigest(email).downcase
        "https://www.gravatar.com/avatar/#{gravatar}.png?s=#{size}"
      else
        "https://www.gravatar.com/avatar"
      end
    end
  end
end
