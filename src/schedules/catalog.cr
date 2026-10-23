require "yaml"
require "json"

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

    def self.from_config(config : JoobQ::Configure = JoobQ.config) : Catalog
      new(-> { from_scheduler_configs(config) })
    end

    def all : Array(Definition)
      @all ||= @source.call
    end

    # Why a schedule cannot run, or nil.
    def problem(definition : Definition) : String?
      definition.problem || begin
        queue = definition.queue
        known = @queues.call
        "Queue #{queue.inspect} is not one of the configured queues" if queue && !known.empty? && !known.includes?(queue)
      end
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
