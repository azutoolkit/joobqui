require "azu"

module JoobQUI::ControlPlane
  struct ConsoleRequest
    include Azu::Request

    getter offset : Int32?
    getter environment : String?

    def initialize(@offset : Int32? = nil, @environment : String? = nil)
    end
  end
end
