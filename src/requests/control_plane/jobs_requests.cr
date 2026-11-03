require "azu"

module JoobQUI::ControlPlane
  struct JobRequest
    include Azu::Request
    getter job_type : String
    getter queue : String
    @[URI::Params::Field(ignore: true)]
    getter payload : JSON::Any = JSON::Any.new(nil)
  end
end
