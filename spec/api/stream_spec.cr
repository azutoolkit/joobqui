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

describe JoobQUI::Api::Stream::Hub do
  # A hub whose reader never gets a connection, so what it has "read" is exactly what `start` recorded.
  new_hub = -> { JoobQUI::Api::Stream::Hub.new(-> : ::Redis { raise "no reader in this spec" }, ApiSpec.store.redis) }

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  describe "noticing that the stream it reads has changed" do
    it "tells clients to refetch when the stream was deleted" do
      add("job.started")
      hub = new_hub.call
      hub.start
      client = JoobQUI::Api::Stream::Client.new
      hub.add(client)

      ApiSpec.store.redis.del(JoobQ::RedisEventSink::STREAM)

      hub.resync.should be_true
      JSON.parse(client.queue.receive.message).tap do |message|
        message["type"].as_s.should eq("stream.gap")
        message["data"]["missed"].as_i.should eq(0)
      end
      hub.last_id.should eq("0-0")
      hub.resync.should be_false # one notice, not one per check
    end

    it "tells clients to refetch when entries it had not read were trimmed away" do
      add("job.started")
      hub = new_hub.call
      hub.start # has read up to here
      add("job.completed")
      add("job.completed")
      ApiSpec.store.redis.command(["XTRIM", JoobQ::RedisEventSink::STREAM, "MAXLEN", "1"])

      hub.resync.should be_true
    end

    it "does not mistake a stream it has not read yet for a changed one" do
      hub = new_hub.call # nothing read: last id is 0-0
      add("job.started")

      hub.resync.should be_false
      hub.last_id.should eq("0-0")
    end

    it "notices a stream deleted and refilled with newer ids, because the entry it had read is gone" do
      add("job.started")
      hub = new_hub.call
      hub.start
      ApiSpec.store.redis.del(JoobQ::RedisEventSink::STREAM)
      sleep 5.milliseconds # ids are milliseconds: an entry added in the same one would get the id that was deleted
      add("job.completed")

      hub.resync.should be_true
    end

    it "does not take a Redis error for a deleted stream" do
      add("job.started")
      hub = new_hub.call
      hub.start
      client = JoobQUI::Api::Stream::Client.new
      hub.add(client)
      unreachable = JoobQUI::Api::Stream::Hub.new(-> : ::Redis { raise "no reader" }, ::Redis::PooledClient.new(host: "127.0.0.1", port: 1, pool_timeout: 0.5))
      unreachable.start rescue nil

      expect_raises(::Redis::Error) { unreachable.resync } # an outage is not a gap
      hub.last_id.should_not eq("0-0")                     # and nothing was reset
    end

    it "stays quiet when only entries it had already read were trimmed" do
      add("job.started")
      add("job.completed")
      hub = new_hub.call
      hub.start
      ApiSpec.store.redis.command(["XTRIM", JoobQ::RedisEventSink::STREAM, "MAXLEN", "1"])

      hub.resync.should be_false
    end

    it "notices a stream that was recreated with ids below where it is reading" do
      add("job.started")
      hub = new_hub.call
      hub.start
      ApiSpec.store.redis.del(JoobQ::RedisEventSink::STREAM)
      ApiSpec.store.redis.command(["XADD", JoobQ::RedisEventSink::STREAM, "1-1", "ts", "1", "type", "job.started", "data", "{}"])

      hub.resync.should be_true
      hub.last_id.should eq("1-1")
    end
  end
end

describe JoobQUI::Api::Stream::Client do
  it "knows how long its peer has been silent, and that any frame resets it" do
    client = JoobQUI::Api::Stream::Client.new
    sleep 30.milliseconds
    client.silent_for.should be >= 20.milliseconds

    client.heard

    client.silent_for.should be < 20.milliseconds
  end
end
