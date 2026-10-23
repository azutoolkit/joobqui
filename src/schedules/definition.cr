require "digest/sha256"
require "json"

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
  class Definition
    getter id : String
    getter kind : Kind
    # The cron pattern, or the interval as text ("every 5 minutes").
    getter expression : String
    getter seconds : Int64?
    getter zone_name : String
    getter zone : Time::Location
    getter job_class : String
    getter args : Hash(String, JSON::Any)
    @checked = false
    @problem : String?
    @queue : String?

    # `ordinal` tells apart entries that are otherwise identical (the second one is 2).
    def initialize(@kind : Kind, @expression : String, @job_class : String, @args : Hash(String, JSON::Any) = {} of String => JSON::Any,
                   @seconds : Int64? = nil, @zone_name : String = "UTC", ordinal : Int32 = 1)
      @zone_known = true
      @zone = begin
        Time::Location.load(@zone_name)
      rescue Time::Location::InvalidLocationNameError
        @zone_known = false
        Time::Location::UTC
      end
      digest = Digest::SHA256.hexdigest("#{@kind}|#{@expression}|#{@seconds}|#{@zone_name}|#{@job_class}|#{@args.to_json}|#{ordinal}")[0, 8]
      @id = "#{@job_class.gsub(/[^A-Za-z0-9]+/, "-").downcase}-#{digest}"
    end

    def name : String
      @job_class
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
      return "Job class #{@job_class} is not registered for scheduling" unless JobTypes.registered?(@job_class)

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

      job = begin
        JobTypes.build(@job_class, @args)
      rescue ex : ArgumentError
        return ex.message
      end
      @queue = job.queue
      known = JSON.parse(job.to_json).as_h.keys - JobTypes::RESERVED
      unknown = @args.keys - known
      "Unknown argument#{unknown.size == 1 ? "" : "s"} for #{@job_class}: #{unknown.join(", ")}" unless unknown.empty?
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
