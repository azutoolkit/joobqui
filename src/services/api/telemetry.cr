module JoobQUI::Api::Telemetry
  # Turns JoobQ's cumulative "jobs processed" counters into rates over time.
  # Kept in memory: a restart starts the charts again (history is not persisted).
  class Sampler
    FINE_EVERY    =      5 # seconds between samples
    FINE_POINTS   =    180 # 15 minutes
    COARSE_EVERY  =     60 # one point per minute…
    COARSE_POINTS = 10_080 # …for 7 days

    # {points, seconds covered, merge this many coarse points into one}
    WINDOWS = {
      "1m"  => {:fine, 60, 1},
      "15m" => {:fine, 900, 1},
      "1h"  => {:coarse, 3_600, 1},
      "24h" => {:coarse, 86_400, 5},
      "7d"  => {:coarse, 604_800, 30},
    }

    @lock = Sync::Mutex.new
    @fine = [] of Views::Series
    @coarse = [] of Views::Series
    @rates = {} of String => Float64
    @last : {Int64, Hash(String, Int64)}?
    @pending = [] of Float64

    def initialize(@read : -> Hash(String, Int64), @clock : -> Int64 = -> { Time.utc.to_unix_ms })
    end

    # Reads the counters once; called every `FINE_EVERY` seconds.
    def tick : Nil
      now = @clock.call
      counts = @read.call
      @lock.synchronize { record(now, counts) }
    end

    def rate(queue : String) : Float64
      @lock.synchronize { @rates[queue]? || 0.0 }
    end

    def total_rate : Float64
      @lock.synchronize { @rates.values.sum }
    end

    def series(window : String) : Array(Views::Series)
      kind, seconds, merge = WINDOWS[window]? || raise Invalid.new("window must be one of #{WINDOWS.keys.join(", ")}")
      @lock.synchronize do
        source = kind == :fine ? @fine : @coarse
        since = (@last.try(&.first) || @clock.call) - seconds * 1000
        merged(source.select { |p| p.t >= since }, merge)
      end
    end

    private def record(now : Int64, counts : Hash(String, Int64)) : Nil
      if previous = @last
        seconds = (now - previous[0]) / 1000.0
        if seconds > 0
          @rates.select! { |queue, _| counts.has_key?(queue) } # a queue that vanished no longer contributes
          # A counter first seen after the first reading started from zero: JoobQ only ever increments them.
          counts.each { |queue, total| @rates[queue] = Math.max(0.0, (total - (previous[1][queue]? || 0_i64)) / seconds) }
          push(@fine, FINE_POINTS, Views::Series.new(now, @rates.values.sum))
          fold(now)
        end
      end
      @last = {now, counts}
    end

    # One coarse point per minute: the average of the fine samples taken during it.
    private def fold(now : Int64) : Nil
      @pending << @rates.values.sum
      return if @pending.size < COARSE_EVERY // FINE_EVERY

      push(@coarse, COARSE_POINTS, Views::Series.new(now, @pending.sum / @pending.size))
      @pending.clear
    end

    private def push(list : Array(Views::Series), cap : Int32, point : Views::Series) : Nil
      list << point
      list.shift if list.size > cap
    end

    private def merged(points : Array(Views::Series), by : Int32) : Array(Views::Series)
      return points if by == 1

      points.each_slice(by).map { |s| Views::Series.new(s.last.t, s.sum(&.v) / s.size) }.to_a
    end
  end
end
