module JoobQUI::Api::Resources
  # A counter of things in progress, with a ceiling: the (max + 1)th caller is turned away with 429 instead of queueing,
  # so a few heavy requests (a replay, a bulk re-pin, an archive read) cannot pile up behind each other.
  class Gate
    def initialize(@max : Int32)
      @count = 0
      @lock = Sync::Mutex.new
    end

    def enter(retry_after : Int32) : Nil
      @lock.synchronize do
        raise TooManyRequests.new(retry_after) if @count >= @max

        @count += 1
      end
    end

    def leave : Nil
      @lock.synchronize { @count -= 1 }
    end

    def hold(retry_after : Int32, & : -> T) : T forall T
      enter(retry_after)
      begin
        yield
      ensure
        leave
      end
    end
  end
end
