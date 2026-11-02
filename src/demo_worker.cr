require "joobq"
require "joobq_pro"
require "./workflows/smoke_test"
require "./workflows/demo/order_fulfilment"
require "./workflows/demo/ledger_close"

# A workflow worker for trying the console against a real engine:
#   REDIS_HOST=... crystal run src/demo_worker.cr
# It runs the orchestrators, the reconciler and the activity queue, publishes lifecycle events to the
# Redis stream (so the console sees them live) and registers itself in the worker list.
JoobQ::Events.subscribe(JoobQ::RedisEventSink.new)

worker = JoobQPro::Workflows::Worker.new(activity_workers: 8)
  .register(JoobQUI::Workflows.smoke_test)
  .register(JoobQUI::Demo.order_fulfilment)
  .register(JoobQUI::Demo.ledger_close)
  .start

registry = JoobQ::WorkerRegistry.new
registry.start

Log.for("demo-worker").info { "Workflow worker running (smoke-test, order-fulfilment, ledger-close). Ctrl-C to stop." }

stop = Channel(Nil).new
{Signal::INT, Signal::TERM}.each { |sig| sig.trap { stop.send(nil) } }
stop.receive

registry.stop
worker.stop
JoobQ::Events::BUS.close
