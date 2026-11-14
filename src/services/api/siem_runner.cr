module JoobQUI::Api::Siem
  # The fiber that streams the audit log: one `Streamer#pass` per tick, only while this instance leads the `siem` lease,
  # the deployment is on Enterprise and a destination is configured (all three read on every tick).
  class Runner
    def initialize(@streamer : Streamer, @backoff : Backoff, @leader : -> Bool, @enterprise : -> Bool,
                   @configured : -> Bool, @sleeper : Time::Span -> Nil, @idle : Time::Span = 5.seconds,
                   @stop_wait : Time::Span = 20.seconds)
      @lock = Sync::Mutex.new
      @done = ::Channel(Nil).new
      @running = false
      @stopped = false
    end

    # One iteration; returns how long to wait before the next.
    def tick : Time::Span
      leader, enterprise, configured = @leader.call, @enterprise.call, @configured.call
      return @idle unless leader && enterprise && configured

      case @streamer.pass
      when :failed
        @backoff.failure(retry: @streamer.last_failure == :retryable)
      when :sent
        @backoff.success
        Time::Span.zero
      else
        @backoff.success
        @idle
      end
    end

    def start : self
      @lock.synchronize do
        return self if @running || @stopped
        @running = true
      end
      spawn(name: "siem-runner") { run }
      self
    end

    # Ends the loop after the pass in progress, waiting for it at most `stop_wait`.
    def stop : Nil
      running = @lock.synchronize { @stopped = true; @running }
      return unless running
      select
      when @done.receive?
      when timeout(@stop_wait)
      end
    end

    private def stopped? : Bool
      @lock.synchronize { @stopped }
    end

    private def run : Nil
      until stopped?
        wait = begin
          tick
        rescue ex
          Streamer::LOG.warn { "SIEM runner failed (#{ex.class})" }
          @idle
        end
        break if stopped?
        @sleeper.call(wait)
      end
    ensure
      @done.close
    end
  end
end
