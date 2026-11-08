require "joobq"
require "joobq_pro"
require "./workflows/smoke_test"
require "./workflows/frontend_e2e"
require "./workflows/demo/order_fulfilment"
require "./workflows/demo/ledger_close"
require "./services/joobqui/operations_publisher"

module JoobQUI::DemoWorker
  def self.seed_sample_archive : Nil
    dir = ENV["JOOBQUI_WORKFLOW_ARCHIVE_DIR"]?.try(&.strip.presence) || return
    path = File.expand_path(dir)
    Dir.mkdir_p(path, 0o700)
    redact = !{"false", "0", "no", "off"}.includes?(ENV["JOOBQUI_WORKFLOW_ARCHIVE_REDACT"]?.try(&.strip.downcase))
    archive = if redact
                JoobQPro::Workflows::FileArchive.new(path,
                  event_redactor: JoobQPro::Workflows::Redaction.strip,
                  state_redactor: JoobQPro::Workflows::Redaction.strip_state)
              else
                JoobQPro::Workflows::FileArchive.new(path)
              end
    redis = JoobQ::RedisStore.instance.redis
    redis.set("joobqui:workflow_archive_configured", "1")
    id = "smoke-test-archived-sample"
    run = archive.read(id)
    if run.nil? && archive.count == 0
      definition = JoobQUI::Workflows.smoke_test.definition
      JoobQPro::Workflows::Store.new(redis).publish_definition(definition)
      started_at = (Time.utc - 8.days).to_unix_ms
      input = JSON.parse({source: "local-dev"}.to_json)
      hello_out = JSON.parse({echoed: {from: "local-dev"}, attempt: 1}.to_json)
      done_out = JSON.parse({echoed: {after: hello_out}, attempt: 1}.to_json)

      state = JoobQPro::Workflows::State.new
      events = [] of JoobQPro::Workflows::HistoryEvent
      append = ->(event : JoobQPro::Workflows::HistoryEvent) do
        stamped = event.with_seq(events.size.to_i64 + 1)
        state.apply(stamped)
        events << stamped
      end

      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::WorkflowStarted,
        ts: started_at, workflow_id: id, name: definition.name, def_hash: definition.hash_id, input: input, parent_id: nil))
      JoobQPro::Workflows::Decider.decide(definition, state, started_at + 10).events.each { |e| append.call(e) }
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted,
        step_id: "hello", attempt: 1, ts: started_at + 20, worker_id: "local-worker"))
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted,
        step_id: "hello", attempt: 1, ts: started_at + 50, output: hello_out))
      JoobQPro::Workflows::Decider.decide(definition, state, started_at + 60).events.each { |e| append.call(e) }
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::TimerFired,
        step_id: "settle", ts: started_at + 1060, timer_id: "step:settle"))
      JoobQPro::Workflows::Decider.decide(definition, state, started_at + 1070).events.each { |e| append.call(e) }
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted,
        step_id: "done", attempt: 1, ts: started_at + 1080, worker_id: "local-worker"))
      append.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted,
        step_id: "done", attempt: 1, ts: started_at + 1110, output: done_out))
      JoobQPro::Workflows::Decider.decide(definition, state, started_at + 1120).events.each { |e| append.call(e) }

      run = archive.write(id, state, events, now: Time.utc.to_unix_ms)
    end
    if run
      JoobQUI::OperationsPublisher.publish_archived(redis, run)
      if redis.hget("joobqui:workflow_retention", "archived").nil?
        redis.hset("joobqui:workflow_retention", {
          "at"                   => run.archived_at.to_s,
          "removed"              => "1",
          "total"                => "1",
          "archived"             => "1",
          "archive_failures"     => "0",
          "archive_failure_list" => "[]",
        })
      end
    end
  rescue ex
    Log.for("demo-worker").warn(exception: ex) { "Could not seed sample workflow archive" }
  end

  def self.run : Nil
    JoobQ::Events.subscribe(JoobQ::RedisEventSink.new)
    seed_sample_archive

    # The demo workflow worker drives the joobq-pro engine, which needs a Pro licence. Without one there is nothing to
    # run, so exit cleanly instead of crashing (the demo worker is a developer convenience, not a shipped product).
    worker = JoobQUI::Pro.try do
      JoobQPro::Workflows::Worker.new(activity_workers: 8)
        .register(JoobQUI::Workflows.smoke_test)
        .register(JoobQUI::Workflows.frontend_e2e)
        .register(JoobQUI::Demo.order_fulfilment)
        .register(JoobQUI::Demo.ledger_close)
        .start
    end

    unless worker
      Log.for("demo-worker").warn { "No JoobQ Pro licence for this deployment's licence key; the demo workflow worker needs Pro and will not start." }
      return
    end

    registry = JoobQ::WorkerRegistry.new
    registry.start

    Log.for("demo-worker").info { "Workflow worker running (smoke-test, frontend-e2e, order-fulfilment, ledger-close). Ctrl-C to stop." }

    stop = ::Channel(Nil).new
    {Signal::INT, Signal::TERM}.each { |sig| sig.trap { stop.send(nil) } }
    stop.receive

    registry.stop
    worker.stop
    JoobQ::Events::BUS.close
  end
end
