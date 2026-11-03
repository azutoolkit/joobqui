module JoobQUI::Api::Endpoints::SearchAttributeRoutes
  struct RegisterRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter name : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter type : JSON::Any?

    def initialize(@name : JSON::Any? = nil, @type : JSON::Any? = nil)
    end
  end

  struct UpsertRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter set : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter remove : JSON::Any?

    def initialize(@set : JSON::Any? = nil, @remove : JSON::Any? = nil)
    end
  end
end
