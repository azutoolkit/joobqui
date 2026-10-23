require "json"

module JoobQUI::Api
  # What the console shows of a job's stored JSON. `redact` is the one place to change what is hidden (for
  # example, mask fields named like secrets): everything that returns or exports a payload goes through it.
  module JobPayload
    # A payload larger than this is not returned whole; see `shown`.
    MAX_BYTES = 16_384
    # In a shortened payload, top-level values bigger than this are replaced by a note of their size.
    FIELD_BYTES = 512

    # Today payloads are shown as stored.
    def self.redact(job : JSON::Any) : JSON::Any
      job
    end

    # The payload to return for a job of `size` stored bytes, and whether it was shortened.
    def self.shown(job : JSON::Any, size : Int32) : {JSON::Any, Bool}
      job = redact(job)
      return {job, false} if size <= MAX_BYTES

      fields = job.as_h?
      return {JSON::Any.new("[#{size} bytes omitted]"), true} unless fields

      short = fields.transform_values do |value|
        bytes = value.to_json.bytesize
        bytes <= FIELD_BYTES ? value : JSON::Any.new("[#{bytes} bytes omitted]")
      end
      {JSON::Any.new(short), true}
    end
  end
end
