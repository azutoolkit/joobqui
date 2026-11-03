module JoobQUI::Api::Endpoints::Tokens
  # `name` is the first thing the call reads, so it is a typed field; `role` and `expires_in_days` are checked after the
  # name's own rules, as they always were.
  struct CreateRequest
    include Contract

    getter name : String
    @[URI::Params::Field(ignore: true)] # a JSON body only
    getter role : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter expires_in_days : JSON::Any?

    def initialize(@name : String, @role : JSON::Any? = nil, @expires_in_days : JSON::Any? = nil)
    end
  end
end
