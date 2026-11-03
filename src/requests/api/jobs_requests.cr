module JoobQUI::Api::Endpoints::Jobs
  # What a bulk call names; the fields stay loose so the messages stay the ones the console has always shown.
  struct BulkRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter state : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter queue : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter jids : JSON::Any?

    def initialize(@state : JSON::Any? = nil, @queue : JSON::Any? = nil, @jids : JSON::Any? = nil)
    end
  end
end
