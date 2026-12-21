module JoobQUI
  # The queues and workflows this server ships for trying the console: the queues `email`, `fail` and `test`
  # (`config/joobq.production.yml`) and the workflows `smoke-test` and `frontend-e2e`. `JOOBQUI_SAMPLES=off` leaves
  # them out, for a console that watches another application's queues and should list nothing else.
  module Samples
    QUEUES    = %w[email fail test]
    WORKFLOWS = %w[smoke-test frontend-e2e]

    def self.enabled?(value : String? = ENV["JOOBQUI_SAMPLES"]?) : Bool
      value.try(&.strip.downcase) != "off"
    end

    # Takes the sample queues out of JoobQ's configuration, so the console no longer lists them and a `--worker`
    # no longer serves them. Returns the names removed.
    def self.drop_queues(config : JoobQ::Configure = JoobQ.config) : Array(String)
      QUEUES.select do |name|
        config.queue_configs.delete(name)
        !config.queues.delete(name).nil?
      end
    end

    # Removes the sample workflows' definitions from Redis, where a start with the samples on left them: the
    # console lists every definition it finds there. Returns how many keys went. A run of a sample workflow that
    # is still going loses its definition: with the samples off, nothing here would carry it on anyway.
    def self.forget_workflows(store : JoobQPro::Workflows::Store) : Int32
      WORKFLOWS.sum do |name|
        keys = [] of String
        cursor = "0"
        loop do
          reply = store.redis.scan(cursor, match: store.key("def", name, "*"), count: 500)
          cursor = reply[0].to_s
          reply[1].as(Array(::Redis::RedisValue)).each { |key| keys << key.to_s }
          break if cursor == "0"
        end
        keys.each { |key| store.redis.del(key) }
        keys.size
      end
    end
  end
end
