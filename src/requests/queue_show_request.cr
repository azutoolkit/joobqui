module JoobQUI
  class Queues::ShowRequest
    include Azu::Request

    getter queue_name : String
    validate queue_name, message: "Queue name is required.", presence: true
  end
end
