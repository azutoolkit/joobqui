require "json"

module JoobQUI::Schedules
  # The job classes a schedule may name. Crystal cannot turn a class name from the configuration into a class at run
  # time, so each one is registered where it is compiled in (`JoobQUI::Schedules::JobTypes.register(EmailJob)`), next
  # to its `QueueFactory.register_job_type`. A schedule's arguments become the job's JSON, so any field of the job
  # (including `queue`) can be set from the configuration.
  module JobTypes
    alias Builder = Proc(String, JoobQ::Job)

    # Fields a job fills in itself; a schedule cannot pin them.
    RESERVED = %w[jid status error]

    @@builders = {} of String => Builder
    @@keys = {} of String => Array(String)
    @@encrypted = Set(String).new

    # The keys come from the class's declared properties (its JSON schema), not from a sample's JSON, which leaves out
    # the ones that are nil.
    #
    # A class with an `encrypted_property` is noted as such (`encrypted?`): its queue needs payload keys to start.
    macro register(job_class)
      ::JoobQUI::Schedules::JobTypes.add({{ job_class.stringify }}, ->(json : String) { {{ job_class }}.from_json(json).as(::JoobQ::Job) },
        ::JoobQUI::Schedules::JobTypes.schema_keys({{ job_class }}.json_schema), ::JoobQUI::Schedules::JobTypes.encrypted_fields?({{ job_class }}))
    end

    # Whether the class declares an `encrypted_property` (decided at compile time).
    def self.encrypted_fields?(job : T.class) : Bool forall T
      {% for iv in T.instance_vars %}
        {% ann = iv.annotation(JSON::Field) %}
        {% if ann && ann[:converter] && ann[:converter].stringify.includes?("Encryption::Field") %}
          return true
        {% end %}
      {% end %}
      false
    end

    def self.schema_keys(schema) : Array(String)
      JSON.parse(schema.to_json)["properties"]?.try(&.as_h.keys) || [] of String
    end

    def self.add(name : String, builder : Builder, keys : Array(String), encrypted : Bool = false) : Nil
      @@builders[name] = builder
      @@keys[name] = keys
      encrypted ? @@encrypted.add(name) : @@encrypted.delete(name)
    end

    # Whether the class has `encrypted_property` arguments.
    def self.encrypted?(name : String) : Bool
      @@encrypted.includes?(name)
    end

    # The argument names a job class accepts.
    def self.keys(name : String) : Array(String)
      @@keys[name]? || [] of String
    end

    def self.registered?(name : String) : Bool
      @@builders.has_key?(name)
    end

    def self.names : Array(String)
      @@builders.keys.sort
    end

    # A new job of the class, with a fresh id, from the schedule's arguments. Raises when the class is not registered or
    # the arguments do not fit the job.
    def self.build(name : String, args : Hash(String, JSON::Any)) : JoobQ::Job
      builder = @@builders[name]? || raise ArgumentError.new("Job class #{name} is not registered for scheduling")
      builder.call(args.reject(RESERVED).to_json)
    rescue ex : JSON::SerializableError
      raise ArgumentError.new("Arguments do not fit #{name}#{ex.attribute.try { |field| " (field #{field})" }}")
    rescue JSON::ParseException
      raise ArgumentError.new("Arguments do not fit #{name}")
    end
  end
end
