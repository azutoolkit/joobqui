# Crystal baseline for script/sdk-gateway-bench: a no-op JoobQ job run by a native JoobQ worker against Redis directly
# (no gateway). Build from the repository root (it uses lib/):
#
#   crystal build --release bench/sdk-gateway/crystal/bench.cr -o bench/sdk-gateway/crystal/bench
#
#   bench worker               run BENCH_QUEUE with BENCH_CONCURRENCY fibers until SIGTERM/SIGINT
#   bench produce COUNT RATE   enqueue COUNT jobs (RATE per second, 0: as fast as possible), print "jid enqueued_at_ms"
#
# The worker publishes JoobQ's lifecycle events to the `joobq:v1:events` stream, where the harness reads `job.completed`,
# as it does for the gateway.
require "joobq"

module GatewayBench
  QUEUE = ENV["BENCH_QUEUE"]? || "bench-crystal"

  struct NoopJob
    include JoobQ::Job

    @queue = QUEUE
    @retries = 0
    @max_retries = 0
    @expires = 1.day.from_now.to_unix_ms

    def initialize
    end

    def perform
    end
  end
end

JoobQ::QueueFactory.register_job_type(GatewayBench::NoopJob)
concurrency = (ENV["BENCH_CONCURRENCY"]? || "8").to_i
JoobQ::QueueFactory.queues[GatewayBench::QUEUE] = JoobQ::QueueFactory.create_queue(GatewayBench::QUEUE, GatewayBench::NoopJob.name, concurrency)

case ARGV[0]?
when "produce"
  count, rate = ARGV[1].to_i, ARGV[2].to_f
  started = Time.instant
  count.times do |i|
    if rate > 0
      due = started + (i / rate).seconds
      wait = due - Time.instant
      sleep wait if wait > Time::Span.zero
    end
    job = GatewayBench::NoopJob.new
    at = Time.utc.to_unix_ms
    JoobQ.add(job)
    STDOUT.puts "#{job.jid} #{at}"
  end
  STDOUT.flush
else
  JoobQ::Events.subscribe(JoobQ::RedisEventSink.new)
  spawn { JoobQ.forge(trap_signals: false) }
  stop = Channel(Nil).new
  {Signal::INT, Signal::TERM}.each { |sig| sig.trap { stop.send(nil) } }
  stop.receive
  JoobQ.shutdown
end
