module JoobQUI
  # Starting while PostgreSQL or Redis is not answering yet (a deploy that brings all three up together) should wait a
  # little instead of dying with a backtrace. `retry` runs the block again, with a growing pause, for up to
  # `JOOBQUI_BOOT_WAIT_SECONDS` (default 60); then it says in one line what could not be reached and exits non-zero.
  module Boot
    Log = ::Log.for("joobqui.boot")

    def self.wait : Time::Span
      (ENV["JOOBQUI_BOOT_WAIT_SECONDS"]?.try(&.to_i?) || 60).clamp(0, 3600).seconds
    end

    def self.retry(what : String, window : Time::Span = wait, first_pause : Time::Span = 1.second, & : -> T) : T forall T
      deadline = Time.instant + window
      pause = first_pause
      loop do
        begin
          return yield
        rescue ex : ::Redis::Error | DB::Error | IO::Error
          if Time.instant + pause > deadline
            STDERR.puts "ERROR: #{what} failed and did not recover within #{window.total_seconds.to_i} seconds: #{Api.clean(ex.message.to_s, 200)}. Is PostgreSQL (DATABASE_URL) and Redis (REDIS_HOST) reachable?"
            exit 1
          end

          Log.warn { "#{what} failed (#{Api.clean(ex.message.to_s, 200)}); trying again in #{pause.total_seconds.to_i}s" }
          sleep pause
          pause = Math.min(pause * 2, 8.seconds)
        end
      end
    end
  end
end
