module JoobQUI::Schedules
  # Code-declared SDK schedules, registered at run time through `POST /api/v1/sdk/schedules` (unlike `sdk_schedules:`
  # in the YAML file, which is static). Kept in one Redis hash so every process — the console that lists them and the
  # runners that fire them — sees the same set. Idempotent by `name`: re-registering the same name replaces its entry.
  #
  # Editing, pausing and deleting a schedule stay admin-only in JoobQUI's own API; the SDK route only registers.
  class SdkStore
    KEY = "joobqui:sdk:declared_schedules"

    # One stored declaration: a job schedule (job_type/queue/payload) or a workflow schedule (workflow/task_queue),
    # on a cron pattern or an interval.
    struct Entry
      include JSON::Serializable

      getter name : String
      getter kind : String # "job" or "workflow"
      getter cron : String?
      getter interval_seconds : Int64?
      getter timezone : String = "UTC"
      # job schedules
      getter queue : String?
      getter job_type : String?
      getter payload : JSON::Any = JSON::Any.new({} of String => JSON::Any)
      getter max_retries : Int32 = 3
      getter encrypt_fields : Array(String) = [] of String
      getter unique_key : String? = nil
      # workflow schedules
      getter workflow : String?
      getter task_queue : String?

      def initialize(@name, @kind, @cron = nil, @interval_seconds = nil, @timezone = "UTC", @queue = nil,
                     @job_type = nil, @payload = JSON::Any.new({} of String => JSON::Any), @max_retries = 3,
                     @encrypt_fields = [] of String, @unique_key = nil, @workflow = nil, @task_queue = nil)
      end
    end

    def initialize(@redis : ::Redis::PooledClient)
    end

    # Stores (or replaces) `entry` by name. Returns whether the name was new.
    def register(entry : Entry) : Bool
      @redis.hset(KEY, entry.name, entry.to_json) == 1
    end

    def get(name : String) : Entry?
      @redis.hget(KEY, name).try { |json| Entry.from_json(json) }
    end

    def entries : Array(Entry)
      @redis.hvals(KEY).compact_map { |json| Entry.from_json(json.to_s) rescue nil }
    end

    # The job-schedule declarations as runnable `Definition`s (workflow schedules fire through the engine scheduler,
    # not the job runner, so they are not returned here).
    def definitions : Array(Definition)
      entries.compact_map do |entry|
        next unless entry.kind == "job" && (job_type = entry.job_type) && (queue = entry.queue)
        spec = Definition::SdkSpec.new(job_type, queue, entry.payload, entry.max_retries, entry.encrypt_fields, entry.unique_key)
        if cron = entry.cron
          Definition.new(Kind::Cron, cron, job_type, {} of String => JSON::Any, nil, entry.timezone, 1, spec, entry.name)
        elsif seconds = entry.interval_seconds
          Definition.new(Kind::Interval, Definition.interval_text(seconds), job_type, {} of String => JSON::Any, seconds, entry.timezone, 1, spec, entry.name)
        end
      end
    end
  end
end
