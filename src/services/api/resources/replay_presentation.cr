module JoobQUI::Api::Resources
  # How a replay's answer leaves the server, for the replay of a live run and the replay of an archived one: the
  # engine's own wording is rebuilt and every event is masked a second time.
  module ReplayPresentation
    include JoobQPro::Workflows

    private def replay_view(raw : ReplayResult) : Views::ReplayView
      result = raw.redacted # the engine masks first; ours follows as a second layer
      divergence = result.divergence.try do |d|
        Views::ReplayDivergence.new(d.index, d.seq, d.kind.to_s.underscore, reason_of(d), masked(d.recorded), masked(d.expected))
      end
      Views::ReplayView.new(result.ok?, result.events, wire(result.status), divergence)
    end

    # The library describes a mismatch with the first 120 characters of each event's data, which can end in the middle of a
    # secret. That wording is not passed on: it is rebuilt from the two events' types and steps, and the data is in
    # `recorded` and `expected`, masked by key. The other reasons name steps, workflows and update reasons only.
    private def reason_of(d : Divergence) : String
      text = if (d.kind.mismatch? && d.reason.starts_with?("history has ")) || d.kind.unexpected?
               head = d.recorded.try { |e| label(e) } || "an event"
               tail = d.expected.try { |e| "decides #{label(e)}" } || "decides nothing at this point"
               same = d.recorded && d.expected && head == label(d.expected.not_nil!)
               "history has #{head} but the code #{tail}#{same ? ", with other content" : ""}"
             else
               d.reason
             end
      Api.clean(JobPayload.redact_text(text), 300)
    end

    private def label(event : HistoryEvent) : String
      step = event.step_id.try { |id| "(#{id}#{event.attempt.try { |n| "##{n}" }})" }
      "#{event.type.to_s.underscore}#{step}"
    end

    private def masked(event : HistoryEvent?) : HistoryEvent?
      event.try { |e| HistoryEvent.new(e.type, JobPayload.redact(e.data), e.step_id, e.attempt, e.ts, e.seq) }
    end

    private def wire(value : Enum) : String
      value.to_s.underscore
    end
  end
end
