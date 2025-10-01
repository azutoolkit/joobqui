module JoobQUI
  class JobLookup::ShowRequest
    include Azu::Request

    getter jid : String
    validate jid, message: "Job ID is required.", presence: true
  end
end

