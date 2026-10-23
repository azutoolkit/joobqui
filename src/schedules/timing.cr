require "cron_parser"

module JoobQUI::Schedules
  # When a schedule fires next. The console's "next runs" and the runner both use these, so what the page promises is
  # what happens.
  module Timing
    # How many matches in a row may add nothing new before the pattern is given up on. A per-second pattern inside a
    # daylight-saving gap or overlap produces thousands of matches that are repeats of ones already found.
    MAX_IDLE = 20_000
    # How many months a pattern may be searched through for one that has its day (`0 0 29 2 *` needs up to eight years).
    MAX_MONTHS = 2_000

    # The next `count` times after `from` that a cron pattern fires, read as wall-clock time in `zone`.
    #
    # The pattern is matched against wall-clock fields on a calendar without daylight saving, and each match is then
    # placed on the timeline. The CronParser gem alone cannot do this: asked for a time inside a gap, Crystal moves it
    # an hour *back*. At a daylight-saving change:
    #
    # - A wall-clock time that does not exist (spring forward) fires shifted forward by the length of the gap (02:30
    #   becomes 03:30), once.
    # - A wall-clock time that happens twice (fall back) fires once, at its first occurrence, when the pattern pins the
    #   hour (`30 1 * * *`, `0 2,3 * * *`): a daily job must not run twice.
    # - A pattern whose hour field is `*` or `*/1`, or `@hourly` (`*/30 * * * *`, `0 * * * *`), is read as elapsed time
    #   and fires at both occurrences, so an hourly job does not skip the repeated hour. Other hour steps (`*/6`) and
    #   pinned hours are wall-clock times: once.
    #
    # Raises ArgumentError when the pattern is not valid or can never match (`0 0 30 2 *`).
    def self.cron(pattern : String, zone : Time::Location, from : Time, count : Int32 = 1) : Array(Time)
      parser = CronParser.new(pattern)
      elapsed = elapsed?(pattern)
      local = from.in(zone)
      wall = Time.utc(local.year, local.month, local.day, local.hour, local.minute, local.second)
      # Started during the first pass of a repeated hour, an elapsed-time pattern still owes the second pass: go back
      # to the wall-clock times whose second occurrence is yet to come.
      rewind = zone.lookup(local).offset - zone.lookup(from + 2.hours).offset
      wall -= rewind.seconds if elapsed && rewind > 0
      bound = from # nothing at or before this is given again
      runs = [] of Time
      pending = [] of Time
      idle = 0

      while runs.size < count
        wall = following(parser, wall)
        candidates = instants(wall, zone, elapsed)
        fresh = candidates.select { |at| at > bound && !pending.includes?(at) }
        if fresh.empty?
          raise ArgumentError.new("the pattern never matches a real date") if (idle += 1) > MAX_IDLE
        else
          idle = 0
          pending.concat(fresh).sort!
        end

        # Later matches never come before the earliest moment of this one, so anything earlier is final.
        horizon = candidates.min
        while (first = pending.first?) && first < horizon && runs.size < count
          runs << first
          bound = first
          pending.shift
        end
      end
      runs.map(&.in(zone))
    end

    # Interval schedules fire on multiples of the interval since the Unix epoch, so every process (and the console)
    # agrees on the next tick without sharing a start time.
    def self.interval(seconds : Int64, zone : Time::Location, from : Time, count : Int32 = 1) : Array(Time)
      raise ArgumentError.new("interval must be at least 1 second") if seconds < 1

      first = (from.to_unix // seconds + 1) * seconds
      Array.new(count) { |i| Time.unix(first + i * seconds).in(zone) }
    end

    # Whether the hour field is `*` or `*/1`, so the pattern means "every so often" rather than "at this hour".
    def self.elapsed?(pattern : String) : Bool
      text = pattern.strip
      return true if text == "@hourly"

      fields = text.split(/\s+/)
      fields.shift if fields.size == 6 # the optional leading seconds field
      hour = fields[1]? || return false
      hour == "*" || hour == "*/1"
    end

    # CronParser raises when it moves into a month that has none of the pattern's days (`0 0 31 * *` going from
    # January into February). There is nothing left in the month it was in either, so carry on from the next month.
    private def self.following(parser : CronParser, wall : Time) : Time
      MAX_MONTHS.times do
        return parser.next(wall)
      rescue Enumerable::EmptyError | IndexError
        wall = Time.utc(wall.year, wall.month, 1) + 1.month
      end
      raise ArgumentError.new("the pattern never matches a real date")
    end

    # The moments a wall-clock time (given as if it were UTC) happens in `zone`, earliest first: one normally, none
    # becomes the time shifted forward by the gap, and in an overlap the first (or both, when `both`).
    private def self.instants(wall : Time, zone : Time::Location, both : Bool) : Array(Time)
      seconds = wall.to_unix
      before = zone.lookup(Time.unix(seconds - 86_400)).offset
      after = zone.lookup(Time.unix(seconds + 86_400)).offset
      valid = [before, after].uniq!.compact_map do |offset|
        moment = Time.unix(seconds - offset)
        moment if zone.lookup(moment).offset == offset
      end.sort!

      return [Time.unix(seconds - before)] if valid.empty?
      both ? valid : [valid.first]
    end
  end
end
