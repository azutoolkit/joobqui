require "json"
require "./job_ports"

module JoobQUI::ControlPlane
  # An explicit supported JSON Schema subset, not a permissive partial validator.
  # Unsupported keywords fail closed; no reference loading or regex evaluation.
  class PayloadValidator
    @steps = 0
    KEYS = %w[$schema title description type properties required additionalProperties items enum anyOf nullable minLength maxLength minimum maximum minItems maxItems format]

    def check(schema : JSON::Any, depth : Int32 = 0, budget = [0]) : Nil
      budget[0] += 1
      raise ApiFailure.new(422, "schema_too_complex") if depth > 24 || budget[0] > 2048
      d = schema.as_h
      raise ApiFailure.new(422, "unsupported_schema") unless d.keys.all? { |key| KEYS.includes?(key) }
      d["properties"]?.try(&.as_h.each_value { |child| check(child, depth + 1, budget) })
      d["anyOf"]?.try(&.as_a.each { |child| check(child, depth + 1, budget) })
      d["items"]?.try { |child| check(child, depth + 1, budget) }
      if extra = d["additionalProperties"]?
        check(extra, depth + 1, budget) unless extra.raw.is_a?(Bool)
      end
    rescue ex : ApiFailure
      raise ex
    rescue
      raise ApiFailure.new(422, "unsupported_schema")
    end

    def validate(schema : JSON::Any, value : JSON::Any, depth : Int32 = 0) : Nil
      @steps = 0 if depth == 0
      @steps += 1
      raise ApiFailure.new(422, "schema_too_complex") if depth > 24 || @steps > 10000
      check(schema) if depth == 0
      definition = schema.as_h
      raise ApiFailure.new(422, "unsupported_schema") unless definition.keys.all? { |key| KEYS.includes?(key) }
      return if value.raw.nil? && definition["nullable"]?.try(&.as_bool) == true
      if alternatives = definition["anyOf"]?
        # Validate all branches structurally too; an unsupported branch must not
        # become a silent validation bypass through another permissive branch.
        matched = alternatives.as_a.any? do |alternative|
          begin
            validate(alternative, value, depth + 1)
            true
          rescue ex : ApiFailure
            raise ex unless ex.code == "invalid_payload"
            false
          end
        end
        raise ApiFailure.new(422, "invalid_payload") unless matched
      end
      if choices = definition["enum"]?
        raise ApiFailure.new(422, "invalid_payload") unless choices.as_a.includes?(value)
      end
      if type = definition["type"]?
        kinds = type.raw.is_a?(String) ? [type.as_s] : type.as_a.map(&.as_s)
        valid = kinds.any? do |kind|
          case kind
          when "object"  then value.raw.is_a?(Hash)
          when "array"   then value.raw.is_a?(Array)
          when "string"  then value.raw.is_a?(String)
          when "integer" then value.raw.is_a?(Int64)
          when "number"  then value.raw.is_a?(Int64) || value.raw.is_a?(Float64)
          when "boolean" then value.raw.is_a?(Bool)
          when "null"    then value.raw.nil?
          else                raise ApiFailure.new(422, "unsupported_schema")
          end
        end
        raise ApiFailure.new(422, "invalid_payload") unless valid
      end
      if object = value.as_h?
        properties = definition["properties"]?.try(&.as_h) || {} of String => JSON::Any
        definition["required"]?.try(&.as_a.each { |key| raise ApiFailure.new(422, "invalid_payload") unless object.has_key?(key.as_s) })
        object.each do |key, field|
          if child = properties[key]?
            validate(child, field, depth + 1)
          elsif extra = definition["additionalProperties"]?
            if extra.raw.is_a?(Bool)
              raise ApiFailure.new(422, "invalid_payload") unless extra.as_bool
            else
              validate(extra, field, depth + 1)
            end
          end
        end
      elsif array = value.as_a?
        bounds(definition, "minItems", "maxItems", array.size.to_i64)
        definition["items"]?.try { |child| array.each { |entry| validate(child, entry, depth + 1) } }
      elsif string = value.as_s?
        bounds(definition, "minLength", "maxLength", string.size.to_i64)
        if format = definition["format"]?
          case format.as_s
          when "uuid"      then UUID.new(string)
          when "date-time" then Time.parse_rfc3339(string)
          when "int32", "int64", "float", "double" # numeric annotations
          else raise ApiFailure.new(422, "unsupported_schema")
          end
        end
      elsif number = value.as_i64?
        if definition["format"]?.try(&.as_s) == "int32" && !(Int32::MIN.to_i64..Int32::MAX.to_i64).includes?(number)
          raise ApiFailure.new(422, "invalid_payload")
        end
        bounds(definition, "minimum", "maximum", number)
      elsif number = value.as_f?
        bounds(definition, "minimum", "maximum", number)
      end
    rescue ex : ApiFailure
      raise ex
    rescue
      raise ApiFailure.new(422, "invalid_payload")
    end

    private def bounds(schema, low, high, number)
      raise ApiFailure.new(422, "invalid_payload") if schema[low]?.try { |v| number < numeric(v) } || schema[high]?.try { |v| number > numeric(v) }
    end

    private def numeric(value)
      value.as_i64? || value.as_f
    end
  end

  module JobRegistryPublisher
    RESERVED = %w[jid queue retries max_retries expires status error]

    # Called inside customer workers, with their job type and configured queue.
    # The console never loads or instantiates customer classes.
    def self.publish(connection, job_class : T.class, queue : String, retries : Int32 = 3, ttl : Time::Span = 24.hours) : Nil forall T
      schema = JSON.parse(job_class.json_schema.to_json)
      fields = schema.as_h
      if properties = fields["properties"]?.try(&.as_h)
        RESERVED.each { |key| properties.delete(key) }
      end
      if required = fields["required"]?.try(&.as_a)
        required.reject! { |key| RESERVED.includes?(key.as_s) }
      end
      fields["additionalProperties"] = JSON::Any.new(false)
      raise ArgumentError.new("Invalid publication defaults") unless (0..1000).includes?(retries) && ttl > Time::Span.zero && ttl <= 7.days && /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(queue)
      PayloadValidator.new.check(schema)
      body = {version: 1, queue: queue, schema: schema, retries: retries, ttl_ms: ttl.total_milliseconds.to_i64}.to_json
      raise ArgumentError.new("Registry entry too large") if body.bytesize > 262144
      connection.command(["SET", "joobqui:registry:v1:#{T.name}", body])
      connection.command(["ZADD", "joobqui:queues:v1", "0", queue])
    end
  end
end
