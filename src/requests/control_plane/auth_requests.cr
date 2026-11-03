require "azu"

module JoobQUI::ControlPlane
  struct PasswordLoginRequest
    include Azu::Request

    getter email : String
    getter password : String
    getter organization_id : String?
    getter challenge : String?
    getter code : String?

    def initialize(
      @email : String = "",
      @password : String = "",
      @organization_id : String? = nil,
      @challenge : String? = nil,
      @code : String? = nil,
    )
    end
  end
end
