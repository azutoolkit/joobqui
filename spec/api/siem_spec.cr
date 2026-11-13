require "./access_support"

private alias Api = JoobQUI::Api

private NOW = Time.utc(2026, 11, 13, 12, 0, 0)

private def event(id : Int64, at : Time = NOW - 1.hour, target : String = "/x", detail : String? = nil) : Api::AuditEvent
  Api::AuditEvent.new(id, at.to_unix_ms, "ada", "admin", "127.0.0.1", "token.create", target, detail, "ok", "req-#{id}")
end

describe "SIEM NDJSON rendering and the settle cut" do
  describe "Siem::Ndjson.render" do
    it "gives an empty string for no events" do
      Api::Siem::Ndjson.render([] of Api::AuditEvent).should eq("")
    end

    it "emits one newline-terminated JSON object per event, in input order" do
      out = Api::Siem::Ndjson.render([event(7_i64), event(3_i64), event(9_i64)])
      out.should end_with("\n")
      lines = out.split('\n', remove_empty: true)
      lines.size.should eq(3)
      lines.map { |line| JSON.parse(line)["id"].as_i64 }.should eq([7_i64, 3_i64, 9_i64])
    end

    it "carries the export fields, an RFC 3339 time and source joobqui" do
      e = event(5_i64, Time.utc(2026, 11, 13, 9, 30, 15), "user:1", "role=admin")
      obj = JSON.parse(Api::Siem::Ndjson.render([e]).chomp).as_h
      obj["id"].as_i64.should eq(5_i64)
      obj["at"].as_i64.should eq(e.at)
      obj["actor"].as_s.should eq("ada")
      obj["role"].as_s.should eq("admin")
      obj["client"].as_s.should eq("127.0.0.1")
      obj["action"].as_s.should eq("token.create")
      obj["target"].as_s.should eq("user:1")
      obj["detail"].as_s.should eq("role=admin")
      obj["outcome"].as_s.should eq("ok")
      obj["request_id"].as_s.should eq("req-5")
      obj["time"].as_s.should eq(Time.unix_ms(e.at).to_utc.to_rfc3339)
      obj["source"].as_s.should eq("joobqui")
    end

    it "keeps a null detail as null" do
      JSON.parse(Api::Siem::Ndjson.render([event(1_i64)]).chomp).as_h["detail"].raw.should be_nil
    end

    it "keeps an event with newlines, quotes, backslashes and non-ASCII on one line that parses back unchanged" do
      target = "a\nb\r\nc \"q\" back\\slash é中\u{1F600}"
      detail = "line1\nline2\t\"x\"\\"
      out = Api::Siem::Ndjson.render([event(1_i64, target: target, detail: detail), event(2_i64)])
      lines = out.split('\n', remove_empty: true)
      lines.size.should eq(2)
      out.count('\n').should eq(2)
      first = JSON.parse(lines[0]).as_h
      first["target"].as_s.should eq(target)
      first["detail"].as_s.should eq(detail)
    end

    it "renders every line as one JSON object, starting with { and ending with }" do
      out = Api::Siem::Ndjson.render([event(1_i64), event(2_i64, detail: "d"), event(3_i64, target: "}")])
      lines = out.split('\n', remove_empty: true)
      lines.size.should eq(3)
      lines.each do |line|
        line.should start_with("{")
        line.should end_with("}")
      end
    end

    it "does not defuse a spreadsheet formula" do
      e = event(1_i64, target: "=SUM(1)", detail: "@cmd")
      obj = JSON.parse(Api::Siem::Ndjson.render([e]).chomp).as_h
      obj["target"].as_s.should eq("=SUM(1)")
      obj["detail"].as_s.should eq("@cmd")
    end
  end

  describe "Siem.cut" do
    ids = ->(events : Array(Api::AuditEvent)) { events.map(&.id) }

    it "returns an empty array for no events" do
      none = [] of Api::AuditEvent
      Api::Siem.cut(none, 0_i64, NOW).should eq(none)
    end

    it "returns everything when there is no gap, however young the rows" do
      events = [event(4_i64, NOW - 1.second), event(5_i64, NOW - 1.second), event(6_i64, NOW)]
      ids.call(Api::Siem.cut(events, 3_i64, NOW)).should eq([4_i64, 5_i64, 6_i64])
    end

    it "passes a gap before a row older than the settle time" do
      events = [event(4_i64, NOW - 1.minute), event(6_i64, NOW - 11.seconds), event(7_i64, NOW - 1.second)]
      ids.call(Api::Siem.cut(events, 3_i64, NOW)).should eq([4_i64, 6_i64, 7_i64])
    end

    it "holds back the row after a gap, and everything later, while that row is younger than the settle time" do
      events = [event(4_i64, NOW - 1.minute), event(5_i64, NOW - 1.minute), event(7_i64, NOW - 9.seconds), event(8_i64, NOW - 1.minute)]
      ids.call(Api::Siem.cut(events, 3_i64, NOW)).should eq([4_i64, 5_i64])
    end

    it "treats a row exactly as old as the settle time as old enough" do
      events = [event(4_i64, NOW - 1.minute), event(6_i64, NOW - 10.seconds)]
      ids.call(Api::Siem.cut(events, 3_i64, NOW)).should eq([4_i64, 6_i64])
      ids.call(Api::Siem.cut(events, 3_i64, NOW, 11.seconds)).should eq([4_i64])
    end

    it "passes the first gap when old and cuts at the second when young" do
      events = [event(1_i64, NOW - 1.hour), event(3_i64, NOW - 1.minute), event(4_i64, NOW - 1.minute), event(6_i64, NOW - 2.seconds), event(7_i64, NOW - 1.second)]
      ids.call(Api::Siem.cut(events, 0_i64, NOW)).should eq([1_i64, 3_i64, 4_i64])
    end

    it "holds back a young first row that follows a gap after the cursor" do
      ids.call(Api::Siem.cut([event(7_i64, NOW - 1.second)], 5_i64, NOW)).should eq([] of Int64)
    end

    it "passes an old first row that follows a gap after the cursor" do
      ids.call(Api::Siem.cut([event(7_i64, NOW - 1.minute)], 5_i64, NOW)).should eq([7_i64])
    end

    it "keeps the rows before a young gap that opens after the cursor's successor" do
      events = [event(6_i64, NOW - 1.second), event(8_i64, NOW - 1.second)]
      ids.call(Api::Siem.cut(events, 5_i64, NOW)).should eq([6_i64])
    end

    it "passes young rows that continue the cursor without a gap" do
      events = [event(6_i64, NOW - 1.second), event(7_i64, NOW)]
      ids.call(Api::Siem.cut(events, 5_i64, NOW)).should eq([6_i64, 7_i64])
    end

    it "passes the first id of an empty log from cursor 0" do
      ids.call(Api::Siem.cut([event(1_i64, NOW)], 0_i64, NOW)).should eq([1_i64])
    end
  end
end
