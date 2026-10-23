module JoobQUI::Api::Views
  struct ScheduleRun
    include JSON::Serializable

    getter at : String
    getter job_id : String
    getter trigger : String
    getter by : String?

    def initialize(@at : String, @job_id : String, @trigger : String, @by : String?)
    end
  end

  struct SchedulePause
    include JSON::Serializable

    getter by : String
    getter at : String

    def initialize(@by : String, @at : String)
    end
  end

  # `kind` is `cron` or `interval`; `expression` the pattern or "every 5 minutes". `next_runs` are RFC 3339 times with
  # the offset of the schedule's own zone (`2026-03-08T09:00:00-04:00`), and are listed even while it is paused (they
  # would be skipped). `problem` says why a schedule that is listed cannot run.
  @[JSON::Serializable::Options(emit_nulls: true)]
  struct Schedule
    include JSON::Serializable

    getter id : String
    getter name : String
    getter kind : String
    getter expression : String
    getter timezone : String
    getter job_class : String
    getter queue : String?
    getter args : Hash(String, JSON::Any)
    getter paused : Bool
    getter paused_by : SchedulePause?
    getter next_runs : Array(String)
    getter last_run : ScheduleRun?
    getter problem : String?

    def initialize(@id, @name, @kind, @expression, @timezone, @job_class, @queue, @args, @paused, @paused_by, @next_runs, @last_run, @problem)
    end
  end
end

module JoobQUI::Api::Resources
  # Turns a schedule and what Redis remembers about it into the console's wire shape.
  class SchedulePresenter
    NEXT_RUNS = 5
    # Argument names that hold secrets; their values never leave the server.
    SECRET   = /password|passwd|pwd|secret|token|api_?key|private_?key|auth|bearer|cookie|credential|dsn/i
    USERINFO = %r{([A-Za-z][A-Za-z0-9+.\-]*://)[^/@\s]+@}
    REDACTED = "[redacted]"

    def initialize(@state : JoobQUI::Schedules::State, @catalog : JoobQUI::Schedules::Catalog, @clock : -> Time = -> { Time.utc })
    end

    def all : Array(Views::Schedule)
      paused = @state.paused
      last = @state.last_runs
      @catalog.all.map { |definition| view(definition, paused[definition.id]?, last[definition.id]?) }
    end

    def one(definition : JoobQUI::Schedules::Definition) : Views::Schedule
      view(definition, @state.paused[definition.id]?, @state.last_runs[definition.id]?)
    end

    # The arguments with the values of secret-looking keys (at any depth) replaced.
    def self.redact(args : Hash(String, JSON::Any)) : Hash(String, JSON::Any)
      args.each_with_object({} of String => JSON::Any) { |(key, value), safe| safe[key] = key.matches?(SECRET) ? JSON::Any.new(REDACTED) : redact(value) }
    end

    def self.redact(value : JSON::Any) : JSON::Any
      if hash = value.as_h?
        JSON::Any.new(redact(hash))
      elsif array = value.as_a?
        JSON::Any.new(array.map { |item| redact(item) })
      elsif text = value.as_s?
        JSON::Any.new(text.gsub(USERINFO, "\\1#{REDACTED}@")) # `postgres://user:pw@host` keeps its host
      else
        value
      end
    end

    private def view(definition : JoobQUI::Schedules::Definition, paused : JoobQUI::Schedules::State::Pause?,
                     last : JoobQUI::Schedules::State::Run?) : Views::Schedule
      problem = @catalog.problem(definition)
      Views::Schedule.new(definition.id, definition.name, definition.kind.wire, definition.expression, definition.zone_name,
        definition.job_class, definition.queue, self.class.redact(definition.args), !paused.nil?,
        paused.try { |p| Views::SchedulePause.new(p.by, p.at.to_rfc3339) },
        problem ? [] of String : definition.next_runs(@clock.call, NEXT_RUNS).map(&.to_s("%FT%T%:z")),
        last.try { |run| Views::ScheduleRun.new(run.at.to_rfc3339, run.job_id, run.trigger, run.by) }, problem)
    end
  end
end
