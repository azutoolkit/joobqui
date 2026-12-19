module JoobQUI::Api::Resources
  # The workflow engine's own exceptions as API errors, so a bad request is a 4xx with a reason and not a 500. The
  # messages quote what the caller sent, so they are masked and cleaned before they leave.
  module EngineErrors
    Log = ::Log.for("joobqui.engine_errors")

    # Runs the block and turns an engine exception into the matching `Api::Error`.
    def self.translate(& : -> T) : T forall T
      yield
    rescue ex : JoobQPro::Workflows::WorkflowNotFound
      raise NotFound.new("Workflow #{Api.clean(ex.id, 200).inspect} does not exist")
    rescue ex : JoobQPro::Workflows::ScheduleNotFound
      raise NotFound.new("Workflow schedule #{Api.clean(ex.id, 100).inspect} does not exist")
    rescue ex : JoobQPro::Workflows::AttributeError
      text = text_of(ex)
      raise Conflict.new(text) if text.includes?("is already registered as")
      raise Invalid.new(text)
    rescue ex : JoobQPro::Workflows::ScheduleError
      text = text_of(ex)
      raise Conflict.new(text) if text.ends_with?("already exists")
      # A paused or finished schedule starts nothing by hand; the engine's hint to force it is not for API callers.
      raise Conflict.new(text.sub(/ \(pass force: true[^)]*\)/, "") + ": resume it first") if text.includes?("(pass force")
      raise Invalid.new(text)
    rescue ex : JoobQPro::Workflows::HistoryTooLarge
      raise Api.error(422, "history_too_large", text_of(ex))
    rescue ex : JoobQPro::Workflows::ConflictError
      raise Api.error(409, "conflict_retry", "The workflow kept changing; try again")
    rescue ex : JoobQPro::Workflows::MigrationConflict
      raise Conflict.new(text_of(ex))
    rescue ex : JoobQPro::Workflows::BuildInUse
      raise Api.error(409, "build_in_use", text_of(ex), JSON.parse({pinned: ex.pinned, workflow: ex.workflow}.to_json))
    rescue ex : JoobQPro::Workflows::UnknownBuild
      raise NotFound.new(text_of(ex))
    rescue ex : JoobQPro::Workflows::BuildError # a retired build, a set conflict, a workflow without a default build
      raise Conflict.new(text_of(ex))
    rescue ex : JoobQPro::Workflows::ScopeError # a scope the definition has not (or no longer) got: the callers check the common cases first
      raise Invalid.new(text_of(ex))
    rescue ex : JoobQPro::Workflows::ArchiveRedacted
      raise Api.error(409, "archive_redacted", "The archived history was redacted, so it cannot be replayed")
    rescue ex : JoobQPro::Workflows::ArchiveError
      Log.error(exception: ex) { "The workflow archive failed: #{text_of(ex)}" }
      raise Unavailable.new("The workflow archive did not answer")
    rescue ex : ArgumentError
      raise Invalid.new(text_of(ex))
    end

    # The exception's text without JoobQ Pro's code suffix (`Api.engine_message`), masked, cleaned and cut.
    def self.text_of(ex : Exception) : String
      Api.clean(JobPayload.redact_text(Api.engine_message(ex)), 300)
    end
  end
end
