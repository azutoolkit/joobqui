module JoobQUI::Api::Endpoints::DeadLetters
  # The jids are read loosely so the messages stay the ones the console has always shown.
  struct RedriveRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter jids : JSON::Any?

    def initialize(@jids : JSON::Any? = nil)
    end
  end

  struct PurgeRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter jids : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter all : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter queue : JSON::Any?

    def initialize(@jids : JSON::Any? = nil, @all : JSON::Any? = nil, @queue : JSON::Any? = nil)
    end
  end
end
