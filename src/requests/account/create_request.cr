module JoobQUI
  class Account::CreateRequest
    include Azu::Request

    getter email : String
    getter password : String
    getter username : String

    validate email, message: "Param grant_type must be present.", presence: true
    validate password, presence: false
    validate username, presence: false

    def to_h
      {
        email:    email,
        password: password,
        username: username,
      }
    end
  end
end
