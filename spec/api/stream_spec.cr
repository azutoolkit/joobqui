require "./support"

private def add(type : String, data = {} of String => String) : String
  ApiSpec.store.redis.command(["XADD", JoobQ::RedisEventSink::STREAM, "*", "ts", "1", "type", type, "data", data.to_json]).to_s
end

describe JoobQUI::Api::Stream do
  describe JoobQUI::Api::Stream::EntryId do
    it "orders ids the way Redis does" do
      parse = ->(s : String) { JoobQUI::Api::Stream::EntryId.parse?(s).not_nil! }
      (parse.call("2-0") > parse.call("1-9")).should be_true
      (parse.call("2-1") > parse.call("2-0")).should be_true
      (parse.call("10-0") > parse.call("9-0")).should be_true # numeric, not text, order
      JoobQUI::Api::Stream::EntryId.parse?("nonsense").should be_nil
    end
  end

  describe JoobQUI::Api::Stream::Wire do
    it "builds the envelope {v, id, ts, type, data} with the payload embedded as JSON" do
      text = JoobQUI::Api::Stream::Wire.entry("5-1", {"ts" => "42", "type" => "queue.paused", "data" => %({"queue":"default"})})

      json = JSON.parse(text)
      json["v"].as_i.should eq(1)
      json["id"].as_s.should eq("5-1")
      json["ts"].as_i.should eq(42)
      json["type"].as_s.should eq("queue.paused")
      json["data"]["queue"].as_s.should eq("default")
    end
  end

  describe JoobQUI::Api::Stream::Client do
    it "drops events for a slow client instead of growing, and counts what it missed" do
      client = JoobQUI::Api::Stream::Client.new
      (JoobQUI::Api::Stream::Client::CAPACITY + 7).times { |i| client.offer(JoobQUI::Api::Stream::Entry.new("#{i}-0", "m")) }

      client.take_missed.should eq(7)
      client.take_missed.should eq(0)
    end

    it "parses only well-formed ids" do
      parse = ->(text : String) { JoobQUI::Api::Stream::EntryId.parse?(text) }

      parse.call("1700000000000-3").should_not be_nil
      ["", "5", "+5-1", " 5-1", "5-1 ", "5-", "-1", "a-b", "99999999999999999999-1"].each { |bad| parse.call(bad).should be_nil }
    end

    it "does not fail when a client disconnects while an event is on its way" do
      client = JoobQUI::Api::Stream::Client.new
      client.close

      client.offer(JoobQUI::Api::Stream::Entry.new("1-0", "m")) # must not raise
    end

    it "skips events already sent during replay" do
      client = JoobQUI::Api::Stream::Client.new
      client.floor = JoobQUI::Api::Stream::EntryId.new(10, 0)

      client.stale?(JoobQUI::Api::Stream::Entry.new("10-0", "m")).should be_true
      client.stale?(JoobQUI::Api::Stream::Entry.new("10-1", "m")).should be_false
      client.stale?(JoobQUI::Api::Stream::Entry.new("", "metrics")).should be_false
    end
  end

  describe JoobQUI::Api::Stream::Hub do
    before_each do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
    end

    it "replays what a reconnecting client missed, and says when nothing was lost" do
      first = add("job.started")
      second = add("job.completed", {jid: "j"})
      third = add("queue.paused")

      entries, gap = ApiSpec.server.hub.replay(first)

      entries.map(&.id).should eq([second, third])
      JSON.parse(entries.first.message)["type"].as_s.should eq("job.completed")
      gap.should be_false
    end

    it "flags a gap when the requested position is older than the stream" do
      add("job.started")
      _, gap = ApiSpec.server.hub.replay("1-0")

      gap.should be_true
    end

    it "ignores a position it cannot parse" do
      add("job.started")
      ApiSpec.server.hub.replay("garbage").should eq({[] of JoobQUI::Api::Stream::Entry, false})
    end

    it "delivers new stream entries to connected clients" do
      hub = JoobQUI::Api::Stream::Hub.new(-> { JoobQUI::Api::Server.connect(ApiSpec.store) }, ApiSpec.store.redis)
      hub.start
      client = JoobQUI::Api::Stream::Client.new
      hub.add(client)
      sleep 100.milliseconds

      id = add("job.started", {jid: "j1"})

      select
      when entry = client.queue.receive
        entry.id.should eq(id)
        JSON.parse(entry.message)["data"]["jid"].as_s.should eq("j1")
      when timeout(5.seconds)
        fail "no event arrived"
      end
      hub.remove(client)
    end

    it "broadcasts local events under the last stored id, so resuming stays valid" do
      add("job.started")
      hub = JoobQUI::Api::Stream::Hub.new(-> { JoobQUI::Api::Server.connect(ApiSpec.store) }, ApiSpec.store.redis)
      hub.start
      client = JoobQUI::Api::Stream::Client.new
      hub.add(client)

      hub.broadcast("metrics.tick", %({"ts":1}))

      message = JSON.parse(client.queue.receive.message)
      message["type"].as_s.should eq("metrics.tick")
      message["id"].as_s.should eq(hub.last_id)
    end
  end
end
