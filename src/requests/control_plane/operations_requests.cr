require "azu"

module JoobQUI::ControlPlane
  struct TenantOperationsRequest
    include Azu::Request

    getter offset : String?
    getter queue : String?
    getter state : String?
    getter id : String?

    def initialize(
      @offset : String? = nil,
      @queue : String? = nil,
      @state : String? = nil,
      @id : String? = nil,
    )
    end
  end

  struct RedriveRequest
    include Azu::Request

    getter position : Int32?
    getter revision : String?

    def initialize(@position : Int32? = nil, @revision : String? = nil)
    end
  end
end
