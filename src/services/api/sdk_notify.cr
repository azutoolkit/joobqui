module JoobQUI::Api
  # Wakes the gateway's waiting long polls when a task becomes available on one of their queues, so a poll answers
  # as soon as there is work instead of looking at Redis on a timer.
  #
  # In this process a waiting poll holds a `Waiter`, woken directly. Every instance also listens on Redis pub/sub:
  # `joobqui:sdk:notify:<queue>` (what another gateway instance announces) and JoobQ's `Keys::EVENTS_LIVE`
  # (`job.enqueued`, what a JoobQ producer such as a Crystal service announces). A notification can be lost (the
  # listener reconnecting, a producer that publishes nothing), so a waiting poll also looks at Redis now and then
  # (`SdkGateway::FALLBACK_CHECK`): a lost notification delays a task, it never strands it.
  class SdkNotify
    PREFIX = "joobqui:sdk:notify:"
    LIVE   = JoobQ::RedisEventSink::LIVE
    # The engine publishes the list (`wf_activities:<queue>`) it sent a step of an SDK workflow to.
    STEPS = JoobQPro::Workflows::ACTIVITY_CHANNEL
    Log   = ::Log.for("joobqui.sdk_gateway")

    # One waiting poll: the queues it waits on and a channel that holds at most one wake-up.
    class Waiter
      getter queues : Array(String)

      def initialize(@queues : Array(String))
        @channel = ::Channel(Nil).new(1)
      end

      def wake : Nil
        select
        when @channel.send(nil)
        else # already woken: one pending wake-up is enough
        end
      end

      # True when woken, false when `span` passed first.
      def wait(span : Time::Span) : Bool
        select
        when @channel.receive
          true
        when timeout(span)
          false
        end
      end
    end

    # This instance's id, carried in what it publishes, so its own listener ignores it (it woke its polls already).
    getter id : String = Random::Secure.hex(8)

    def initialize(@redis : ::Redis::PooledClient, @connect : -> ::Redis)
      @lock = Sync::Mutex.new
      @waiters = {} of String => Array(Waiter)
      @running = Atomic(Bool).new(false)
      @listening = Atomic(Bool).new(false)
      @connection = nil.as(::Redis?)
    end

    def register(queues : Array(String)) : Waiter
      waiter = Waiter.new(queues)
      @lock.synchronize do
        queues.each { |queue| (@waiters[queue] ||= [] of Waiter) << waiter }
      end
      waiter
    end

    def unregister(waiter : Waiter) : Nil
      @lock.synchronize do
        waiter.queues.each do |queue|
          next unless list = @waiters[queue]?
          list.delete(waiter)
          @waiters.delete(queue) if list.empty?
        end
      end
    end

    # Wakes this process's polls waiting on `queue` (all of them: one wins the task, the others wait again).
    def wake(queue : String) : Nil
      waiting = @lock.synchronize { @waiters[queue]?.try(&.dup) }
      waiting.try &.each(&.wake)
    end

    # Wakes this process's polls on `queues` and tells the other instances.
    def notify(queues : Enumerable(String)) : Nil
      distinct = queues.to_set
      return if distinct.empty?
      distinct.each { |queue| wake(queue) }
      @redis.pipelined do |pipe|
        distinct.each { |queue| announce(pipe, queue) }
      end
    rescue ex : ::Redis::Error | IO::Error
      Log.debug(exception: ex) { "Could not publish an SDK task notification" } # the fallback check finds the task
    end

    # Tells the other instances about `queue` in a pipeline the caller sends (with the push that queued the task); the
    # caller wakes this process's polls (`wake`) once the pipeline ran.
    def announce(pipe, queue : String) : Nil
      pipe.publish(PREFIX + queue, @id)
    end

    def notify(queue : String) : Nil
      notify({queue})
    end

    def listening? : Bool
      @listening.get
    end

    # Starts the fiber that hears the other instances' notifications and JoobQ's enqueue events.
    def start : self
      _, first = @running.compare_and_set(false, true)
      return self unless first
      spawn(name: "sdk-gateway-notify") { listen_forever }
      self
    end

    # Ends the subscription (the listener sees its own stop message and unsubscribes).
    def stop : Nil
      return unless @running.swap(false)
      @redis.publish(PREFIX, "stop:#{@id}")
    rescue ex : ::Redis::Error | IO::Error
      Log.debug(exception: ex) { "Could not stop the SDK notification listener" }
    end

    private def listen_forever : Nil
      while @running.get
        connection = nil.as(::Redis?)
        begin
          conn = @connect.call
          connection = conn
          conn.psubscribe(PREFIX + "*", LIVE, STEPS) do |on|
            on.psubscribe { |_, _| @listening.set(true) }
            on.pmessage { |_, channel, message| heard(conn, channel, message) }
          end
        rescue ex
          @listening.set(false)
          Log.warn(exception: ex) { "SDK notification listener lost its connection; reconnecting" } if @running.get
          sleep 1.second if @running.get
        ensure
          @listening.set(false)
          connection.try { |c| c.close rescue nil }
        end
      end
    end

    private def heard(connection : ::Redis, channel : String, message : String) : Nil
      if channel == LIVE
        enqueued(message)
      elsif channel == STEPS
        list_prefix = JoobQPro::Workflows::QUEUE + ":"
        wake(message[list_prefix.size..]) if message.starts_with?(list_prefix) # polls wait on the queue's own name
      elsif channel == PREFIX
        connection.punsubscribe([PREFIX + "*", LIVE, STEPS]) if message == "stop:#{@id}" || !@running.get
      elsif message != @id
        wake(channel[PREFIX.size..])
      end
    end

    # A JoobQ `job.enqueued` event (`{"type": "job.enqueued", "data": {"queue": ...}}`); everything else on the live
    # channel is skipped before it is parsed.
    private def enqueued(message : String) : Nil
      return unless message.includes?("job.enqueued")
      event = JSON.parse(message)
      return unless event["type"]?.try(&.as_s?) == "job.enqueued"
      queue = event["data"]?.try(&.["queue"]?).try(&.as_s?)
      wake(queue) if queue
    rescue JSON::ParseException
    end
  end
end
