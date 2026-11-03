require "azu"

module JoobQUI::ControlPlane
  struct OnboardingRequest
    include Azu::Request

    getter slug : String?
    getter name : String?
    getter credentials : String?

    def initialize(@slug : String? = nil, @name : String? = nil, @credentials : String? = nil)
    end
  end
end
