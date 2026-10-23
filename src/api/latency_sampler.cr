module JoobQUI::Api::Telemetry
  # Job run-time percentiles over time, from the histogram JoobQ's workers add to (`JoobQ::Latency`).
  #
  # Like the throughput `Sampler` it works on a cumulative counter: each tick subtracts the previous reading,
  # which leaves the distribution of the jobs that ran in between. Those distributions are kept, not their
  # percentiles, so merging them for a long window is exact (percentiles cannot be averaged). Kept in memory:
  # a restart starts the charts again.
  class LatencySampler
    LATEST_SECONDS = 60

    # Jobs that ran in the interval ending at `t`, counted per bucket.
    record Interval, t : Int64, counts : Array(Int64) do
      def total : Int64
        counts.sum
      end

      def merge(other : Interval) : Interval
        Interval.new(Math.max(t, other.t), counts.zip(other.counts).map { |(a, b)| a + b })
      end
    end

    @lock = Sync::Mutex.new
    @fine = [] of Interval
    @coarse = [] of Interval
    @pending = [] of Interval
    @last : Hash(String, Array(Int64))?

    def initialize(@read : -> Hash(String, Array(Int64)), @clock : -> Int64 = -> { Time.utc.to_unix_ms })
    end

    # Reads the histogram once; called every `Sampler::FINE_EVERY` seconds.
    def tick : Nil
      now = @clock.call
      totals = @read.call
      @lock.synchronize { record(now, totals) }
    end

    # {p50, p95, p99} series in milliseconds; intervals in which no job ran leave a gap.
    def series(window : String) : Views::Latency
      kind, seconds, merge = Sampler::WINDOWS[window]? || raise Invalid.new("window must be one of #{Sampler::WINDOWS.keys.join(", ")}")
      @lock.synchronize do
        source = kind == :fine ? @fine : @coarse
        since = @clock.call - seconds * 1000
        points = grouped(source.select { |i| i.t >= since }, merge).select { |i| i.total > 0 }
        Views::Latency.new(*{0.5, 0.95, 0.99}.map { |q| points.map { |i| Views::Series.new(i.t, percentile(i.counts, q).not_nil!) } })
      end
    end

    # The percentiles of the last minute, for the headline number; nil while nothing ran.
    def latest : {Float64, Float64, Float64}?
      @lock.synchronize do
        since = @clock.call - LATEST_SECONDS * 1000
        recent = @fine.select { |i| i.t > since }
        return if recent.empty?

        merged = recent.reduce { |a, b| a.merge(b) }
        return if merged.total == 0

        {percentile(merged.counts, 0.5).not_nil!, percentile(merged.counts, 0.95).not_nil!, percentile(merged.counts, 0.99).not_nil!}
      end
    end

    # The middle, in milliseconds, of the bucket holding the `q` quantile; nil for an empty histogram.
    def percentile(counts : Array(Int64), q : Float64) : Float64?
      total = counts.sum
      return if total == 0

      rank = (q * total).ceil.to_i64.clamp(1_i64, total)
      seen = 0_i64
      counts.each_with_index do |count, bucket|
        seen += count
        return (JoobQ::Latency.middle_seconds(bucket) * 1000).round(3) if seen >= rank
      end
      nil
    end

    private def record(now : Int64, totals : Hash(String, Array(Int64))) : Nil
      if previous = @last
        interval = Interval.new(now, delta(previous, totals))
        push(@fine, Sampler::FINE_POINTS, interval)
        fold(interval)
      end
      @last = totals
    end

    # What ran since the last reading, all queues together. A queue is compared with itself: one that is new
    # counts whole, one that is gone counts nothing, and one whose own total went down was reset (Redis was
    # emptied), so what it reads now is all new.
    private def delta(previous : Hash(String, Array(Int64)), current : Hash(String, Array(Int64))) : Array(Int64)
      current.each_with_object(Array(Int64).new(JoobQ::Latency::BUCKET_COUNT, 0_i64)) do |(queue, counts), sum|
        before = previous[queue]?
        fresh = before.nil? || counts.sum < before.sum ? counts : counts.zip(before).map { |(cur, prev)| Math.max(cur - prev, 0_i64) }
        fresh.each_with_index { |count, bucket| sum[bucket] += count }
      end
    end

    # One coarse point per minute: the intervals taken during it, merged.
    private def fold(interval : Interval) : Nil
      @pending << interval
      return if @pending.size < Sampler::COARSE_EVERY // Sampler::FINE_EVERY

      push(@coarse, Sampler::COARSE_POINTS, @pending.reduce { |a, b| a.merge(b) })
      @pending.clear
    end

    private def push(list : Array(Interval), cap : Int32, interval : Interval) : Nil
      list << interval
      list.shift if list.size > cap
    end

    private def grouped(points : Array(Interval), by : Int32) : Array(Interval)
      return points if by == 1

      points.each_slice(by).map { |slice| slice.reduce { |a, b| a.merge(b) } }.to_a
    end
  end
end
