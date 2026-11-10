module JoobQUI::Schedules
  # The schedules this deployment knows about: the `schedulers:` section of JoobQ's YAML configuration (read the same
  # way by the API server and the workers, which is how the console can list what a separate worker process runs).
  #
  # JoobQ keeps schedules registered in code inside the process that registered them, without a job class or any trace
  # in Redis, so those cannot be listed from here; put them in the configuration to manage them.
  class Catalog
    # `queues` names the queues that exist, to catch a schedule aimed at one that does not. Empty means unknown (a process
    # that does not load the queue configuration), and then nothing is flagged.
    def initialize(@source : -> Array(Definition), @queues : -> Array(String) = -> { JoobQ.config.queues.keys })
    end

    # The deployment's schedules: JoobQ's own `schedulers:` entries (compiled-in Crystal jobs), JoobQUI's own
    # `sdk_schedules:` entries (read from the YAML file JoobQ loaded, or `sdk_file`), and the code-declared SDK job
    # schedules in `dynamic` (registered through `POST /sdk/schedules`), if given.
    def self.from_config(config : JoobQ::Configure = JoobQ.config, sdk_file : String? = nil, dynamic : SdkStore? = nil) : Catalog
      file = sdk_file || default_config_file
      # The YAML-backed schedules are read once at boot; only the code-declared ones (Redis) are re-read on refresh.
      static = from_scheduler_configs(config) + sdk_from_file(file)
      new(-> { static + (dynamic.try(&.definitions) || [] of Definition) })
    end

    # How long a read is kept: code-declared schedules (registered through the SDK gateway while the process runs)
    # show up in the console, and can be paused there, within this long.
    KEEP = 15.seconds

    def all : Array(Definition)
      kept = @all
      return kept if kept && (read = @read_at) && Time.instant - read < KEEP
      refresh
    end

    # Re-reads the source, discarding the memoized list (used by the runner to pick up code-declared schedules).
    def refresh : Array(Definition)
      @read_at = Time.instant
      @all = @source.call
    end

    # Why a schedule cannot run, or nil.
    def problem(definition : Definition) : String?
      if own = definition.problem
        return own
      end
      # An SDK schedule's queue is not one of JoobQ's configured queues (SDK workers own their queues), so the
      # "configured queue" check is only for compiled-in Crystal jobs.
      return nil if definition.sdk?
      queue = definition.queue
      known = @queues.call
      "Queue #{queue.inspect} is not one of the configured queues" if queue && !known.empty? && !known.includes?(queue)
    end

    def find?(id : String) : Definition?
      all.find { |definition| definition.id == id }
    end

    def self.from_scheduler_configs(config : JoobQ::Configure) : Array(Definition)
      found = [] of Definition
      config.scheduler_configs.each do |scheduler|
        scheduler[:cron_jobs].each do |job|
          add(found) { |ordinal| Definition.new(Kind::Cron, job[:pattern].strip, job[:job], json_args(job[:args]), nil, scheduler[:timezone], ordinal) }
        end
        scheduler[:recurring_jobs].each do |job|
          seconds = job[:interval].total_seconds.to_i64
          add(found) { |ordinal| Definition.new(Kind::Interval, Definition.interval_text(seconds), job[:job], json_args(job[:args]), seconds, scheduler[:timezone], ordinal) }
        end
      end
      found
    end

    # The YAML file JoobQ loads its configuration from (so `sdk_schedules:` can live beside `joobq:`), discovered the
    # same way JoobQ discovers it, falling back to the shipped production file.
    def self.default_config_file : String
      ENV["JOOBQ_CONFIG_FILE"]?.try(&.strip.presence) ||
        ENV["JOOBQ_CONFIG_PATH"]?.try(&.strip.presence) ||
        "config/joobq.production.yml"
    end

    # The `sdk_schedules:` entries from `file`, or none when the file or the section is absent (or malformed: a bad
    # entry is logged and skipped so one typo does not take out every schedule).
    def self.sdk_from_file(file : String) : Array(Definition)
      return [] of Definition unless File.file?(file)
      root = YAML.parse(File.read(file))
      list = root["sdk_schedules"]?.try(&.as_a?) || return [] of Definition
      found = [] of Definition
      list.each do |entry|
        begin
          sdk_entry(found, entry)
        rescue ex
          Log.warn(exception: ex) { "Skipped an sdk_schedules entry: #{ex.message}" }
        end
      end
      found
    rescue ex
      Log.warn(exception: ex) { "Could not read sdk_schedules from #{file}" }
      [] of Definition
    end

    Log = ::Log.for("joobqui.schedules")

    private def self.sdk_entry(found : Array(Definition), entry : YAML::Any) : Nil
      map = entry.as_h? || raise "entry must be a mapping"
      name = str(map, "name") || raise "entry needs a name"
      job_type = str(map, "job_type") || raise "entry #{name.inspect} needs a job_type"
      queue = str(map, "queue") || raise "entry #{name.inspect} needs a queue"
      cron = str(map, "cron")
      every = str(map, "every")
      raise "entry #{name.inspect} needs exactly one of cron or every" unless (cron.nil? ^ every.nil?)
      zone = str(map, "timezone") || "UTC"
      payload = map["payload"]?.try { |p| json(p.raw) } || JSON::Any.new({} of String => JSON::Any)
      max_retries = map["max_retries"]?.try(&.as_i?) || 3
      encrypt_fields = map["encrypt_fields"]?.try(&.as_a?.try(&.compact_map(&.as_s?))) || [] of String
      unique_key = str(map, "unique_key")
      spec = Definition::SdkSpec.new(job_type, queue, payload, max_retries, encrypt_fields, unique_key)

      if cron
        add(found) { |ordinal| Definition.new(Kind::Cron, cron.strip, job_type, {} of String => JSON::Any, nil, zone, ordinal, spec, name) }
      else
        seconds = interval_seconds(every.not_nil!)
        add(found) { |ordinal| Definition.new(Kind::Interval, Definition.interval_text(seconds), job_type, {} of String => JSON::Any, seconds, zone, ordinal, spec, name) }
      end
    end

    private def self.str(map : Hash(YAML::Any, YAML::Any), key : String) : String?
      map[key]?.try(&.as_s?).try(&.strip.presence)
    end

    # Parses an interval such as "90 seconds", "5 minutes", "1 hour", "2 days" (the same words JoobQ accepts).
    def self.interval_seconds(text : String) : Int64
      parts = text.strip.split
      raise "interval #{text.inspect} must be '<count> <unit>'" unless parts.size == 2
      count = parts[0].to_i64? || raise "interval #{text.inspect} must start with a number"
      unit = parts[1].downcase.rstrip('s')
      per = case unit
            when "second" then 1_i64
            when "minute" then 60_i64
            when "hour"   then 3600_i64
            when "day"    then 86_400_i64
            else               raise "interval #{text.inspect} has an unknown unit #{parts[1].inspect}"
            end
      count * per
    end

    # Identical entries get different ids, so each can be paused on its own.
    private def self.add(found : Array(Definition), & : Int32 -> Definition) : Nil
      ordinal = 1
      definition = yield ordinal
      while found.any? { |other| other.id == definition.id }
        ordinal += 1
        definition = yield ordinal
      end
      found << definition
    end

    private def self.json_args(args : Hash(String, YAML::Any)) : Hash(String, JSON::Any)
      args.transform_values { |value| json(value.raw) }
    end

    private def self.json(raw) : JSON::Any
      case raw
      when Nil, Bool, Int64, Float64, String
        JSON::Any.new(raw)
      when Array
        JSON::Any.new(raw.map { |item| json(item.as(YAML::Any).raw) })
      when Hash
        JSON::Any.new(raw.each_with_object({} of String => JSON::Any) { |(key, item), hash| hash[key.to_s] = json(item.as(YAML::Any).raw) })
      else
        JSON::Any.new(raw.to_s)
      end
    end
  end
end
