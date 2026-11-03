require "azu"

module JoobQUI::ControlPlane
  struct ManagementRequest
    include Azu::Request

    getter offset : String?
    getter environment : String?

    def initialize(@offset : String? = nil, @environment : String? = nil)
    end
  end
end
