module JoobQUI::Api::Siem
  # The wait after a failed pass: 1 s doubling to 5 min, scaled by 1 + 0.1 * jitter (jitter in -1.0..1.0).
  class Backoff
    FIRST = 1.second
    CAP   = 300.seconds

    # The wait the next failure returns (before jitter).
    getter delay : Time::Span = FIRST

    def initialize(@jitter : -> Float64 = -> { 0.0 })
    end

    # A failure that retrying cannot fix (`retry: false`) waits at the cap.
    def failure(retry : Bool = true) : Time::Span
      wait = retry ? @delay : CAP
      @delay = {@delay * 2, CAP}.min
      wait * (1 + 0.1 * @jitter.call)
    end

    def success : Nil
      @delay = FIRST
    end
  end
end
