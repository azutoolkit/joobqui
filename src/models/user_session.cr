module JoobQUI
  struct UserSession
    include Session::SessionData
    DEFAULT_SIZE = 64

    property username : String? = ""
    property user_id : Int64? = nil
    property email : String = ""


    def authenticated? : Bool
      !user_id.nil?
    end

    def gravatar_url(size : Int32 = DEFAULT_SIZE)
      if email.size > 0 && size > 0
        gravatar = Digest::MD5.hexdigest(email).downcase
        url = "http://gravatar.com/avatar/#{gravatar}.png?s=#{size}"
      else
        "http://www.gravatar.com/avatar"
      end
    end
  end
end
