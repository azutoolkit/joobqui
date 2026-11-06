module JoobQUI::Schedules
  enum Kind
    Cron
    Interval

    def wire : String
      to_s.downcase
    end
  end

  # One configured schedule: what runs, how often, and in which zone. The id is derived from those fields, so it is the
  # same in every process and survives a restart; editing a schedule gives it a new id, so it starts unpaused.
  #
  # A schedule is either a compiled-in Crystal job (`job_class` registered in `JobTypes`) or an SDK job (`sdk`), which
  # names any job type an SDK worker runs and carries its own queue, so it needs no `JobTypes.register`.
  class Definition
    # An SDK schedule's job: what an `sdk_schedules:` entry fires, written through `SdkJobWriter` onto a queue any SDK
    # worker claims, so the job's class need not be compiled into JoobQUI (no `JobTypes.register`). `job_type` is the
    # SDK job name, `queue` the queue it lands on.
    record SdkSpec,
      job_type : String,
      queue : String,
      payload : JSON::Any = JSON::Any.new({} of String => JSON::Any),
      max_retries : Int32 = 3,
      encrypt_fields : Array(String) = [] of String,
      unique_key : String? = nil do
      include JSON::Serializable
    end

    getter id : String
    getter kind : Kind
    # The cron pattern, or the interval as text ("every 5 minutes").
    getter expression : String
    getter seconds : Int64?
    getter zone_name : String
    getter zone : Time::Location
    getter job_class : String
    getter args : Hash(String, JSON::Any)
    getter sdk : SdkSpec?
    @display_name : String
    @checked = false
    @problem : String?
    @queue : String?

    # `ordinal` tells apart entries that are otherwise identical (the second one is 2). For an SDK schedule, pass
    # `sdk` and a display `name`; `job_class` then carries the SDK job type and no `JobTypes` registration is needed.
    def initialize(@kind : Kind, @expression : String, @job_class : String, @args : Hash(String, JSON::Any) = {} of String => JSON::Any,
                   @seconds : Int64? = nil, @zone_name : String = "UTC", ordinal : Int32 = 1,
                   @sdk : SdkSpec? = nil, name : String? = nil)
      @display_name = name || @job_class
      @zone_known = true
      @zone = begin
        Time::Location.load(@zone_name)
      rescue Time::Location::InvalidLocationNameError
        @zone_known = false
        Time::Location::UTC
      end
      # A compiled-in Crystal schedule keeps the exact id it had before SDK schedules existed, so a pause stored in
      # Redis by its id survives an upgrade. An SDK schedule derives its id from its own fields (and display name).
      @id = if spec = @sdk
              digest = Digest::SHA256.hexdigest("sdk|#{@display_name}|#{@kind}|#{@expression}|#{@seconds}|#{@zone_name}|#{@job_class}|#{spec.to_json}|#{ordinal}")[0, 8]
              "#{@display_name.gsub(/[^A-Za-z0-9]+/, "-").downcase}-#{digest}"
            else
              digest = Digest::SHA256.hexdigest("#{@kind}|#{@expression}|#{@seconds}|#{@zone_name}|#{@job_class}|#{@args.to_json}|#{ordinal}")[0, 8]
              "#{@job_class.gsub(/[^A-Za-z0-9]+/, "-").downcase}-#{digest}"
            end
    end

    def sdk? : Bool
      !@sdk.nil?
    end

    def name : String
      @display_name
    end

    def self.interval_text(seconds : Int64) : String
      unit, size = if seconds % 86400 == 0
                     {"day", 86400}
                   elsif seconds % 3600 == 0
                     {"hour", 3600}
                   elsif seconds % 60 == 0
                     {"minute", 60}
                   else
                     {"second", 1}
                   end
      count = seconds // size
      count == 1 ? "every #{unit}" : "every #{count} #{unit}s"
    end

    # Why this schedule cannot run, or nil. Such a schedule is still listed, so a typo in the configuration shows.
    # Worked out once: a definition never changes.
    def problem : String?
      return @problem if @checked

      @problem = check
      @checked = true
      @problem
    end

    # The queue the job lands on: the job's own, or `queue` from the arguments. Nil when the schedule cannot build its job.
    def queue : String?
      problem
      @queue
    end

    private def check : String?
      return "Unknown time zone #{@zone_name.inspect}" unless @zone_known

      if timing = check_timing
        return timing
      end

      if spec = @sdk
        # An SDK schedule names any job type a worker runs; no compiled-in class, so only the queue must be present.
        return "SDK schedule #{@display_name.inspect} needs a queue" if spec.queue.strip.empty?
        return "SDK schedule #{@display_name.inspect} needs a job_type" if spec.job_type.strip.empty?
        @queue = spec.queue
        return nil
      end

      return "Job class #{@job_class} is not registered for scheduling" unless JobTypes.registered?(@job_class)
      job = begin
        JobTypes.build(@job_class, @args)
      rescue ex : ArgumentError
        return ex.message
      end
      @queue = job.queue
      unknown = @args.keys - (JobTypes.keys(@job_class) - JobTypes::RESERVED)
      "Unknown argument#{unknown.size == 1 ? "" : "s"} for #{@job_class}: #{unknown.join(", ")}" unless unknown.empty?
    end

    # Validates the cron pattern or interval; nil when fine.
    private def check_timing : String?
      case kind
      in .cron?
        begin
          Timing.cron(@expression, @zone, Time.utc)
        rescue ex : ArgumentError
          return "Invalid cron pattern: #{ex.message}"
        end
      in .interval?
        return "Interval must be at least 1 second" if (@seconds || 0_i64) < 1
      end
      nil
    end

    # The next `count` times it fires after `from`; empty when the schedule is invalid.
    def next_runs(from : Time, count : Int32 = 5) : Array(Time)
      case kind
      in .cron?
        Timing.cron(@expression, @zone, from, count)
      in .interval?
        Timing.interval(@seconds || 0_i64, @zone, from, count)
      end
    rescue ArgumentError
      [] of Time
    end
  end
end
