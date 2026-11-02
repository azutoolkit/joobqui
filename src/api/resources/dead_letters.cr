module JoobQUI::Api::Resources
  # The dead-letter set: paged list and atomic bulk re-drive / purge.
  class DeadLetters
    MAX_BULK = 500

    def initialize(@dead : JoobQ::DeadLetterQueue, @catalog : QueueCatalog)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::DeadLetters::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::DeadLetters::RedriveEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::DeadLetters::PurgeEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def known!(queue : String?) : Nil
      raise NotFound.new("Queue #{queue.inspect} does not exist") if queue && !@catalog.includes?(queue)
    end

    def list(queue : String?, offset : Int32, limit : Int32) : Views::Page(Views::DeadLetter)
      Cursor.page(offset, limit, ->(from : Int32, count : Int32) { @dead.page(from, count, queue).map { |e| Views::DeadLetter.from(e) } })
    end

    def redrive(jids : JSON::Any?, req : Request) : JoobQ::DeadLetterQueue::Outcome
      list = jids(jids)
      note = req.audit("dlq.redrive", "dlq", "#{list.size} jid#{"s" unless list.size == 1}")
      outcome = @dead.redrive(list)
      note.detail = "#{list.size} jid#{"s" unless list.size == 1}, #{outcome.succeeded} re-driven"
      outcome
    end

    # `{jids: [...]}` removes those entries; `{all: true, queue: name|null}` removes everything matching.
    def purge(jids : JSON::Any?, all : JSON::Any?, queue : JSON::Any?, req : Request) : JoobQ::DeadLetterQueue::Outcome
      unless all.try(&.as_bool?)
        list = jids(jids)
        note = req.audit("dlq.purge", "dlq", "#{list.size} jid#{"s" unless list.size == 1}")
        outcome = @dead.purge(list)
        note.detail = "#{list.size} jid#{"s" unless list.size == 1}, #{outcome.succeeded} removed"
        return outcome
      end

      name = queue.try { |q| q.as_s? || raise Invalid.new("queue must be a string or null") }
      known!(name)

      note = req.audit("dlq.purge", name ? "queue #{Api.clean(name, 80)}" : "dlq", "all")
      removed = @dead.purge_all(name)
      note.detail = "all, #{removed} removed"
      JoobQ::DeadLetterQueue::Outcome.new(removed)
    end

    private def jids(raw : JSON::Any?) : Array(String)
      list = raw.try(&.as_a?) || raise Invalid.new("jids must be a list")
      raise Invalid.new("jids must not be empty") if list.empty?
      raise Invalid.new("at most #{MAX_BULK} jids per call") if list.size > MAX_BULK

      list.map { |j| j.as_s? || raise Invalid.new("jids must be strings") }
    end
  end
end
