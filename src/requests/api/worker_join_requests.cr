module JoobQUI::Api::Endpoints::WorkerJoin
  # `{name, expires_in_days?}`: `expires_in_days` from 1 to 365, absent or null for a token that does not expire.
  struct CreateRequest
    include Contract

    getter name : String
    @[URI::Params::Field(ignore: true)] # a JSON body only
    getter expires_in_days : JSON::Any?

    def initialize(@name : String, @expires_in_days : JSON::Any? = nil)
    end
  end
end
