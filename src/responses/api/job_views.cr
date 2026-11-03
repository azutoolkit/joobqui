require "json"
require "../../services/api/job_payload"

module JoobQUI::Api
  # Where a job is in its life. `Retrying` jobs sit in the delayed set like `Delayed` ones, marked by their status.
  enum JobState
    Waiting
    Processing
    Delayed
    Retrying
    Dead

    def wire : String
      to_s.downcase
    end

    def self.from_wire?(text : String?) : JobState?
      text.try { |name| parse?(name.strip) }
    end

    # Delayed and retrying jobs live in the same sorted set.
    def scheduled? : Bool
      delayed? || retrying?
    end
  end

  module Views
    @[JSON::Serializable::Options(emit_nulls: true)]
    record Job, jid : String, queue : String, state : String, status : String?, retries : Int32?, max_retries : Int32?,
      expires : Int64?, scheduled_at : Int64?, error : String?, size : Int32, truncated : Bool, job : JSON::Any do
      include JSON::Serializable

      # nil for a stored value that is not a job (no JSON object, no jid): it cannot be shown or acted on.
      # `score` is the run time of a job in the delayed set.
      def self.from(member : String, state : JobState, queue : String, score : Int64? = nil) : Job?
        parsed = JSON.parse(member)
        fields = parsed.as_h? || return
        jid = fields["jid"]?.try(&.as_s?) || return
        size = member.bytesize
        body, truncated = JobPayload.shown(parsed, size)
        error = JobPayload.redact_text(fields["error"]?.try { |e| e.as_h?.try(&.["message"]?).try(&.as_s?) || e.as_s? })

        new(jid, fields["queue"]?.try(&.as_s?) || queue, state.wire, fields["status"]?.try(&.as_s?),
          fields["retries"]?.try(&.as_i?), fields["max_retries"]?.try(&.as_i?), fields["expires"]?.try(&.as_i64?),
          score, error, size, truncated, body)
      rescue JSON::ParseException
        nil
      end
    end

    # `total` is the size of the whole list when it is cheap to know; `truncated` says a search stopped at its limit.
    @[JSON::Serializable::Options(emit_nulls: true)]
    record JobPage, items : Array(Job), next_cursor : String?, total : Int64?, truncated : Bool do
      include JSON::Serializable
    end

    # What a bulk retry or delete did to each requested jid. `unsearched` are jids the search gave up on at its
    # limit: they may exist, so they are not `missing`.
    record JobOutcome, succeeded : Int32, missing : Array(String), unsupported : Array(String), conflicted : Array(String),
      unsearched : Array(String) = [] of String do
      include JSON::Serializable

      def self.from(outcome : JoobQ::DeadLetterQueue::Outcome) : JobOutcome
        new(outcome.succeeded, outcome.missing, outcome.unredrivable, outcome.conflicted)
      end
    end
  end
end
