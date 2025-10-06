module JoobQUI
  class Account::CreateRequest
    include Azu::Request

    getter email : String
    getter password : String
    getter username : String

    validate email, message: "Email is required.", presence: true
    validate password, message: "Password is required.", presence: true
    validate username, message: "Username is required.", presence: true

    def to_h
      {
        email:    email,
        password: password,
        username: username,
      }
    end
  end
end
