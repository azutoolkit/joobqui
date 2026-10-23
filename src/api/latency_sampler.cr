module JoobQUI::Api::Telemetry
  # Job run-time percentiles over time, from the histogram JoobQ's workers add to (`JoobQ::Latency`).
  #
  # Like the throughput `Sampler` it works on a cumulative counter: each tick subtracts the previous reading,
  # which leaves the distribution of the jobs that ran in between. Those distributions are kept, not their
  # percentiles, so merging them for a long window is exact (percentiles cannot be averaged). Each interval keeps
  # the histograms per queue, only for queues that ran jobs in it, so one queue can be charted on its own and
  # the cost follows the queues that are busy: about 450 bytes per busy queue per minute kept, so at most about
  # 90 MB for the 7-day window with `MAX_QUEUES` queues busy around the clock. Queues past that limit are counted
  # together as "(other)", so the all-queue numbers stay right. Kept in memory: a restart starts the charts again.
  class LatencySampler
    LATEST_SECONDS = 60
    MAX_QUEUES     = 20
    OTHER          = "(other)"

    # Jobs that ran in the interval ending at `t`, counted per bucket and queue.
    record Interval, t : Int64, by_queue : Hash(String, Array(Int64)) do
      # The buckets of one queue, or of all of them added together; empty counts for a queue that ran nothing.
      def counts(queue : String? = nil) : Array(Int64)
        zero = Array(Int64).new(JoobQ::Latency::BUCKET_COUNT, 0_i64)
        return by_queue[queue]? || zero if queue

        by_queue.each_value.reduce(zero) { |sum, counts| sum.zip(counts).map { |(a, b)| a + b } }
      end

      def merge(other : Interval) : Interval
        merged = by_queue.dup
        other.by_queue.each { |queue, counts| merged[queue] = (mine = merged[queue]?) ? mine.zip(counts).map { |(a, b)| a + b } : counts }
        Interval.new(Math.max(t, other.t), merged)
      end
    end

    @lock = Sync::Mutex.new
    @fine = [] of Interval
    @coarse = [] of Interval
    @pending = [] of Interval
    @last : Hash(String, Array(Int64))?
    @names = Set(String).new
    @overflowed = false

    def initialize(@read : -> Hash(String, Array(Int64)), @clock : -> Int64 = -> { Time.utc.to_unix_ms })
    end

    # Reads the histogram once; called every `Sampler::FINE_EVERY` seconds.
    def tick : Nil
      now = @clock.call
      totals = @read.call
      @lock.synchronize { record(now, totals) }
    end

    # The queues that have run jobs since the server started (or since `clear`), by name; at most `MAX_QUEUES`,
    # then "(other)" for the rest.
    def queues : Array(String)
      @lock.synchronize { @names.to_a.sort!.tap { |names| names << OTHER if @overflowed } }
    end

    # Forgets everything sampled so far; for specs that empty Redis.
    def clear : Nil
      @lock.synchronize do
        @fine.clear
        @coarse.clear
        @pending.clear
        @names.clear
        @overflowed = false
        @last = nil
      end
    end

    # {p50, p95, p99} series in milliseconds, of one queue or of all; intervals in which no job ran leave a gap.
    def series(window : String, queue : String? = nil) : Views::Latency
      kind, seconds, merge = Sampler::WINDOWS[window]? || raise Invalid.new("window must be one of #{Sampler::WINDOWS.keys.join(", ")}")
      @lock.synchronize do
        source = kind == :fine ? @fine : @coarse
        since = @clock.call - seconds * 1000
        points = grouped(source.select { |i| i.t >= since }, merge).compact_map { |i| (counts = i.counts(queue)).sum > 0 ? {i.t, counts} : nil }
        Views::Latency.new(*{0.5, 0.95, 0.99}.map { |q| points.map { |(t, counts)| Views::Series.new(t, percentile(counts, q).not_nil!) } })
      end
    end

    # The percentiles of the last minute, for the headline number; nil while nothing ran.
    def latest(queue : String? = nil) : {Float64, Float64, Float64}?
      @lock.synchronize { percentiles(recent, queue) }
    end

    # The same for every queue that ran a job in the last minute, from one merge of the last minute.
    def latest_by_queue : Hash(String, {Float64, Float64, Float64})
      @lock.synchronize do
        merged = recent
        return {} of String => {Float64, Float64, Float64} unless merged

        merged.by_queue.keys.compact_map { |queue| percentiles(merged, queue).try { |p| {queue, p} } }.to_h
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

    # What ran in the last `LATEST_SECONDS`, merged; nil when nothing was sampled.
    private def recent : Interval?
      since = @clock.call - LATEST_SECONDS * 1000
      @fine.select { |i| i.t > since }.reduce? { |a, b| a.merge(b) }
    end

    private def percentiles(merged : Interval?, queue : String?) : {Float64, Float64, Float64}?
      return unless merged

      counts = merged.counts(queue)
      return if counts.sum == 0

      {percentile(counts, 0.5).not_nil!, percentile(counts, 0.95).not_nil!, percentile(counts, 0.99).not_nil!}
    end

    private def record(now : Int64, totals : Hash(String, Array(Int64))) : Nil
      if previous = @last
        interval = Interval.new(now, delta(previous, totals))
        push(@fine, Sampler::FINE_POINTS, interval)
        fold(interval)
      end
      @last = totals
    end

    # What ran since the last reading, per queue (those that ran nothing are left out). A queue is compared with
    # itself: one that is new counts whole, one that is gone counts nothing, and one whose own total went down
    # was reset (Redis was emptied), so what it reads now is all new.
    private def delta(previous : Hash(String, Array(Int64)), current : Hash(String, Array(Int64))) : Hash(String, Array(Int64))
      current.each_with_object({} of String => Array(Int64)) do |(queue, counts), ran|
        before = previous[queue]?
        fresh = before.nil? || counts.sum < before.sum ? counts : counts.zip(before).map { |(cur, prev)| Math.max(cur - prev, 0_i64) }
        next unless fresh.any?(&.positive?)

        name = track(queue)
        ran[name] = (mine = ran[name]?) ? mine.zip(fresh).map { |(a, b)| a + b } : fresh
      end
    end

    # The name a queue is kept under: its own while there is room for another, "(other)" after that.
    private def track(queue : String) : String
      return queue if @names.includes?(queue)
      if @names.size >= MAX_QUEUES
        @overflowed = true
        return OTHER
      end

      @names << queue
      queue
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
