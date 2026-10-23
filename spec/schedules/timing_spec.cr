require "spec"
require "../../src/schedules"

private def utc(text : String) : Time
  Time.parse_rfc3339(text)
end

private def cron(pattern : String, zone : String, from : String, count = 1) : Array(String)
  JoobQUI::Schedules::Timing.cron(pattern, Time::Location.load(zone), utc(from), count).map { |time| time.to_utc.to_rfc3339 }
end

describe JoobQUI::Schedules::Timing do
  describe ".cron" do
    it "reads the pattern as wall-clock time in the zone, in winter and in summer" do
      cron("0 9 * * *", "America/New_York", "2026-01-10T12:00:00Z").should eq(["2026-01-10T14:00:00Z"]) # 09:00 EST
      cron("0 9 * * *", "America/New_York", "2026-07-10T12:00:00Z").should eq(["2026-07-10T13:00:00Z"]) # 09:00 EDT
      cron("0 9 * * *", "America/New_York", "2026-07-10T14:00:00Z").should eq(["2026-07-11T13:00:00Z"]) # today's has passed
      cron("30 8 * * *", "Asia/Kolkata", "2026-05-01T00:00:00Z").should eq(["2026-05-01T03:00:00Z"])
      cron("0 9 * * *", "UTC", "2026-05-01T08:59:59Z").should eq(["2026-05-01T09:00:00Z"])
    end

    it "is strictly after the given time" do
      cron("0 9 * * *", "UTC", "2026-05-01T09:00:00Z").should eq(["2026-05-02T09:00:00Z"])
      cron("*/5 * * * *", "UTC", "2026-05-01T09:05:30Z").should eq(["2026-05-01T09:10:00Z"])
    end

    it "keeps the local hour across the spring-forward change" do
      cron("0 9 * * *", "America/New_York", "2026-03-07T15:00:00Z", 3).should eq(
        ["2026-03-08T13:00:00Z", "2026-03-09T13:00:00Z", "2026-03-10T13:00:00Z"]) # 14:00Z the day before the change
      cron("0 9 * * *", "America/New_York", "2026-03-06T15:00:00Z").should eq(["2026-03-07T14:00:00Z"])
    end

    it "keeps the local hour across the fall-back change" do
      cron("0 9 * * *", "America/New_York", "2026-10-31T15:00:00Z", 3).should eq(
        ["2026-11-01T14:00:00Z", "2026-11-02T14:00:00Z", "2026-11-03T14:00:00Z"]) # 13:00Z before the change, 14:00Z after
    end

    it "shifts a wall-clock time that does not exist forward by the length of the gap, and fires it once" do
      cron("30 2 * * *", "America/New_York", "2026-03-07T12:00:00Z", 3).should eq(
        ["2026-03-08T07:30:00Z", "2026-03-09T06:30:00Z", "2026-03-10T06:30:00Z"]) # 03:30 EDT on the change, then 02:30 EDT
    end

    it "does not repeat or skip times around the gap for frequent patterns" do
      cron("*/30 * * * *", "America/New_York", "2026-03-08T05:45:00Z", 5).should eq(
        ["2026-03-08T06:00:00Z", "2026-03-08T06:30:00Z", "2026-03-08T07:00:00Z", "2026-03-08T07:30:00Z", "2026-03-08T08:00:00Z"])
    end

    it "fires a wall-clock time that happens twice once" do
      runs = JoobQUI::Schedules::Timing.cron("30 1 * * *", Time::Location.load("America/New_York"), utc("2026-11-01T04:00:00Z"), 3)
      runs.map { |time| time.to_utc.to_rfc3339 }.should eq(["2026-11-01T05:30:00Z", "2026-11-02T06:30:00Z", "2026-11-03T06:30:00Z"])
    end

    it "always moves forward through a change" do
      zone = Time::Location.load("Europe/London")
      runs = JoobQUI::Schedules::Timing.cron("*/20 * * * *", zone, utc("2026-03-29T00:00:00Z"), 12)
      runs.each_cons(2) { |pair| pair[1].should be > pair[0] }
    end

    it "handles weekdays, month days and lists" do
      cron("0 0 * * 1", "UTC", "2026-05-01T00:00:00Z", 2).should eq(["2026-05-04T00:00:00Z", "2026-05-11T00:00:00Z"]) # Mondays
      cron("0 0 31 * *", "UTC", "2026-01-31T00:00:00Z", 3).should eq(["2026-03-31T00:00:00Z", "2026-05-31T00:00:00Z", "2026-07-31T00:00:00Z"])
      cron("15,45 6-7 * * *", "UTC", "2026-05-01T06:20:00Z", 3).should eq(["2026-05-01T06:45:00Z", "2026-05-01T07:15:00Z", "2026-05-01T07:45:00Z"])
      cron("@daily", "Europe/Madrid", "2026-07-01T00:00:00Z").should eq(["2026-07-01T22:00:00Z"]) # 00:00 CEST on the 2nd
    end

    it "refuses a pattern that is invalid or never matches" do
      zone = Time::Location::UTC
      expect_raises(ArgumentError) { JoobQUI::Schedules::Timing.cron("nope", zone, Time.utc) }
      expect_raises(ArgumentError) { JoobQUI::Schedules::Timing.cron("0 0 30 2 *", zone, Time.utc) }
    end
  end

  describe ".interval" do
    it "fires on multiples of the interval since the epoch" do
      zone = Time::Location.load("America/New_York")
      runs = JoobQUI::Schedules::Timing.interval(300_i64, zone, utc("2026-05-01T12:02:10Z"), 3)
      runs.map { |time| time.to_utc.to_rfc3339 }.should eq(["2026-05-01T12:05:00Z", "2026-05-01T12:10:00Z", "2026-05-01T12:15:00Z"])
      runs[0].location.name.should eq("America/New_York")
    end

    it "is strictly after the given time and rejects less than a second" do
      JoobQUI::Schedules::Timing.interval(60_i64, Time::Location::UTC, utc("2026-05-01T12:05:00Z")).first.to_rfc3339.should eq("2026-05-01T12:06:00Z")
      expect_raises(ArgumentError) { JoobQUI::Schedules::Timing.interval(0_i64, Time::Location::UTC, Time.utc) }
    end
  end
end
