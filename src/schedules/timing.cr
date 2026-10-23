require "cron_parser"

module JoobQUI::Schedules
  # When a schedule fires next. The console's "next runs" and the runner both use these, so what the page promises is
  # what happens.
  module Timing
    # Stops a pattern that matches only inside daylight-saving gaps from searching forever.
    MAX_STEPS = 2_000

    # The next `count` times after `from` that a cron pattern fires, read as wall-clock time in `zone`.
    #
    # The pattern is matched against wall-clock fields on a calendar without daylight saving, and each match is then
    # placed on the timeline: a wall-clock time that does not exist (spring forward) fires shifted forward by the length
    # of the gap (02:30 becomes 03:30), and one that happens twice (fall back) fires once, at its first occurrence. The
    # CronParser gem alone cannot do this: asked for a time inside a gap, Crystal moves it an hour *back*.
    #
    # Raises ArgumentError when the pattern is not valid or can never match (`0 0 30 2 *`).
    def self.cron(pattern : String, zone : Time::Location, from : Time, count : Int32 = 1) : Array(Time)
      parser = CronParser.new(pattern)
      local = from.in(zone)
      wall = Time.utc(local.year, local.month, local.day, local.hour, local.minute, local.second)
      last = from
      steps = 0

      Array(Time).new(count).tap do |runs|
        while runs.size < count
          raise ArgumentError.new("the pattern never matches a real date") if (steps += 1) > MAX_STEPS

          wall = following(parser, wall)
          at = instant(wall, zone)
          next unless at > last # a shifted time can land on or before one already given

          runs << at
          last = at
        end
      end
    end

    # Interval schedules fire on multiples of the interval since the Unix epoch, so every process (and the console)
    # agrees on the next tick without sharing a start time.
    def self.interval(seconds : Int64, zone : Time::Location, from : Time, count : Int32 = 1) : Array(Time)
      raise ArgumentError.new("interval must be at least 1 second") if seconds < 1

      first = (from.to_unix // seconds + 1) * seconds
      Array.new(count) { |i| Time.unix(first + i * seconds).in(zone) }
    end

    # CronParser raises when it moves into a month that has none of the pattern's days (`0 0 31 * *` going from
    # January into February). There is nothing left in the month it was in either, so carry on from the next month.
    private def self.following(parser : CronParser, wall : Time) : Time
      MAX_STEPS.times do
        return parser.next(wall)
      rescue Enumerable::EmptyError | IndexError
        wall = Time.utc(wall.year, wall.month, 1) + 1.month
      end
      raise ArgumentError.new("the pattern never matches a real date")
    end

    # The moment a wall-clock time (given as if it were UTC) happens in `zone`.
    private def self.instant(wall : Time, zone : Time::Location) : Time
      seconds = wall.to_unix
      before = zone.lookup(Time.unix(seconds - 86_400)).offset
      after = zone.lookup(Time.unix(seconds + 86_400)).offset
      valid = [before, after].uniq!.compact_map do |offset|
        moment = Time.unix(seconds - offset)
        moment if zone.lookup(moment).offset == offset
      end

      (valid.min? || Time.unix(seconds - before)).in(zone)
    end
  end
end
