require "json"

module JoobQUI::Schedules
  # What the console and the runner share about schedules, kept in Redis so every process sees it: which are paused,
  # when each last ran, which tick has been taken, and the limits on "run now".
  class State
    PAUSED    = "joobqui:schedules:paused"
    LAST_RUN  = "joobqui:schedules:last_run"
    TICK      = "joobqui:schedules:tick"
    COOLDOWN  = "joobqui:schedules:run_now"
    TICK_KEEP = 2.hours

    # Per schedule, a second manual run waits this long; per caller, at most this many in a minute.
    RUN_NOW_COOLDOWN = 10
    RUN_NOW_PER_MIN  = 12

    record Pause, by : String, at : Time do
      include JSON::Serializable
    end

    record Run, at : Time, job_id : String, trigger : String, by : String? do
      include JSON::Serializable
    end

    def initialize(@redis : ::Redis::PooledClient, @clock : -> Time = -> { Time.utc })
    end

    def paused?(id : String) : Bool
      @redis.hexists(PAUSED, id) == 1
    end

    def paused : Hash(String, Pause)
      decode(@redis.hgetall(PAUSED)) { |json| Pause.from_json(json) }
    end

    def pause(id : String, by : String) : Nil
      @redis.hsetnx(PAUSED, id, Pause.new(by, @clock.call).to_json) # pausing twice keeps who paused it first
    end

    def resume(id : String) : Nil
      @redis.hdel(PAUSED, id)
    end

    def last_runs : Hash(String, Run)
      decode(@redis.hgetall(LAST_RUN)) { |json| Run.from_json(json) }
    end

    # Forgets the last run of schedules that are no longer configured.
    def trim_last_runs(keep : Array(String)) : Int32
      gone = @redis.hkeys(LAST_RUN).map(&.to_s) - keep
      gone.each { |id| @redis.hdel(LAST_RUN, id) }
      gone.size
    end

    def record_run(id : String, job_id : String, trigger : String, by : String? = nil) : Nil
      @redis.hset(LAST_RUN, id, Run.new(@clock.call, job_id, trigger, by).to_json)
    end

    # Takes the right to fire one tick of a schedule. Of several runners (one per worker process) only the first to ask
    # gets true.
    def claim(id : String, tick : Time) : Bool
      @redis.set("#{TICK}:#{id}:#{tick.to_unix}", "1", ex: TICK_KEEP.total_seconds.to_i, nx: true) == "OK"
    end

    # Gives a tick back (its job could not be enqueued), so another process may take it.
    def release(id : String, tick : Time) : Nil
      @redis.del("#{TICK}:#{id}:#{tick.to_unix}")
    end

    # Seconds to wait before this caller may run this schedule now, or nil when it may (and counts the run). A refusal
    # by the schedule's cooldown does not use up the caller's budget, and neither does a refusal by the budget use the cooldown.
    def run_now_wait(id : String, caller : String) : Int32?
      cooldown = "#{COOLDOWN}:schedule:#{id}"
      return remaining(cooldown, RUN_NOW_COOLDOWN) unless @redis.set(cooldown, "1", ex: RUN_NOW_COOLDOWN, nx: true) == "OK"

      budget = "#{COOLDOWN}:caller:#{caller}"
      used = @redis.incr(budget)
      @redis.expire(budget, 60) if used == 1 || @redis.ttl(budget) < 0 # the first count starts the minute
      return if used <= RUN_NOW_PER_MIN

      @redis.del(cooldown)
      remaining(budget, 60)
    end

    # An entry that no longer parses is skipped rather than failing the whole list.
    private def decode(raw : Hash(String, String), & : String -> T) : Hash(String, T) forall T
      raw.each_with_object({} of String => T) do |(id, json), found|
        found[id] = yield json
      rescue JSON::ParseException | JSON::SerializableError
      end
    end

    private def remaining(key : String, fallback : Int32) : Int32
      ttl = @redis.ttl(key)
      ttl > 0 ? ttl.to_i : fallback
    end
  end
end
