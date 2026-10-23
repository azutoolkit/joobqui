module JoobQUI::Api::Resources
  # The workflow engine's own exceptions as API errors, so a bad request is a 4xx with a reason and not a 500. The
  # messages quote what the caller sent, so they are masked and cleaned before they leave.
  module EngineErrors
    # Runs the block and turns an engine exception into the matching `Api::Error`.
    def self.translate(& : -> T) : T forall T
      yield
    rescue ex : JoobQPro::Workflows::WorkflowNotFound
      raise NotFound.new("Workflow #{Api.clean(ex.message.to_s, 200).inspect} does not exist")
    rescue ex : JoobQPro::Workflows::ScheduleNotFound
      raise NotFound.new("Workflow schedule #{Api.clean(ex.message.to_s, 100).inspect} does not exist")
    rescue ex : JoobQPro::Workflows::AttributeError
      text = text_of(ex)
      raise Conflict.new(text) if text.includes?("is already registered as")
      raise Invalid.new(text)
    rescue ex : JoobQPro::Workflows::ScheduleError
      text = text_of(ex)
      raise Conflict.new(text) if text.ends_with?("already exists")
      raise Invalid.new(text)
    rescue ex : ArgumentError
      raise Invalid.new(text_of(ex))
    end

    def self.text_of(ex : Exception) : String
      Api.clean(JobPayload.redact_text(ex.message.to_s), 300)
    end
  end
end
