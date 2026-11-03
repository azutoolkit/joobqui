require "azu"

module JoobQUI::ControlPlane
  struct LicensingRequest
    include Azu::Request

    getter origin : String?
    getter client_id : String?
    getter challenge : String?
    getter state : String?
    getter redirect_uri : String?
    getter scope : String?
    getter nonce : String?

    def initialize(
      @origin : String? = nil,
      @client_id : String? = nil,
      @challenge : String? = nil,
      @state : String? = nil,
      @redirect_uri : String? = nil,
      @scope : String? = nil,
      @nonce : String? = nil,
    )
    end
  end
end
