require "./support"

private def waiting(count : Int32, queue = "default") : Array(String)
  Array.new(count) { ApiSpec.store.enqueue(ApiSpecJob.new(queue)) }
end

# A claimed job: in JoobQ's shared (pre-0.6) list by default, or in an owner's list or the SDK gateway's.
private def processing(queue = "default", list = JoobQ::Keys.processing(queue)) : String
  job = ApiSpecJob.new(queue)
  ApiSpec.store.redis.lpush(list, job.to_json)
  job.jid.to_s
end

private def delayed(queue = "default", delay = 60_000_i64) : String
  job = ApiSpecJob.new(queue)
  ApiSpec.store.schedule_job(job.to_json, Time.utc.to_unix_ms + delay)
  job.jid.to_s
end

private def retrying(queue = "default") : String
  job = ApiSpecJob.new(queue)
  job.retrying!
  ApiSpec.store.move_to_retry(job, queue, 60_000_i64)
  job.jid.to_s
end

# How many SCAN calls Redis has served so far (INFO commandstats).
private def scan_calls : Int64
  ApiSpec.store.redis.info("commandstats")["cmdstat_scan"]?.try(&.[/calls=(\d+)/, 1]?).try(&.to_i64) || 0_i64
end

private def dead(queue = "default") : String
  job = ApiSpecJob.new(queue)
  ApiSpec.store.move_to_dead_letter(job, queue)
  job.jid.to_s
end

private def jids(reply : ApiSpec::Reply) : Array(String)
  reply["items"].as_a.map { |item| item["jid"].as_s }
end

describe "job API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "lists a queue's waiting jobs next-to-run first, with a cursor and the queue's length" do
    ids = waiting(5)
    waiting(1, "mailers")

    first = ApiSpec.get("/api/v1/queues/default/jobs?limit=2")
    jids(first).should eq(ids.first(2)) # producers push to the tail and workers take the head: oldest first
    first["total"].as_i.should eq(5)
    first["items"][0]["state"].as_s.should eq("waiting")
    first["items"][0]["queue"].as_s.should eq("default")
    first["items"][0]["job"]["jid"].as_s.should eq(ids.first)

    second = ApiSpec.get("/api/v1/queues/default/jobs?limit=2&cursor=#{first["next_cursor"].as_s}")
    last = ApiSpec.get("/api/v1/queues/default/jobs?limit=2&cursor=#{second["next_cursor"].as_s}")
    (jids(first) + jids(second) + jids(last)).should eq(ids)
    last["next_cursor"].raw.should be_nil

    ApiSpec.get("/api/v1/queues/ghost/jobs").status.should eq(404)
    ApiSpec.get("/api/v1/queues/default/jobs?cursor=%25%25").status.should eq(422)
  end

  it "lists delayed jobs soonest first, and retrying ones apart from the rest" do
    later = delayed("default", 120_000_i64)
    sooner = delayed("default", 30_000_i64)
    retry_id = retrying

    all = ApiSpec.get("/api/v1/jobs?state=delayed")
    jids(all)[0].should eq(sooner)
    jids(all).sort.should eq([later, sooner, retry_id].sort)
    all["total"].as_i.should eq(3)
    all["items"][0]["scheduled_at"].as_i64.should be > Time.utc.to_unix_ms

    only = ApiSpec.get("/api/v1/jobs?state=retrying")
    jids(only).should eq([retry_id])
    only["items"][0]["state"].as_s.should eq("retrying")
    only["truncated"].as_bool.should be_false
  end

  it "lists processing jobs across queues or for one, paging over them" do
    a = processing("default")
    b = processing("default")
    c = processing("mailers")

    every = ApiSpec.get("/api/v1/jobs?state=processing")
    jids(every).sort.should eq([a, b, c].sort)
    every["total"].as_i.should eq(3)
    jids(ApiSpec.get("/api/v1/jobs?state=processing&queue=mailers")).should eq([c])

    one = ApiSpec.get("/api/v1/jobs?state=processing&limit=2")
    two = ApiSpec.get("/api/v1/jobs?state=processing&limit=2&cursor=#{one["next_cursor"].as_s}")
    (jids(one) + jids(two)).sort.should eq([a, b, c].sort)
  end

  it "lists, counts and finds the jobs of every processing list: owners' (JoobQ 0.6+) and SDK leases" do
    owned = processing("default", JoobQ::Keys.processing("default", "host-1:42"))
    leased = processing("default", JoobQUI::Api::Resources::SdkGateway::PROCESSING_PREFIX + "default")
    shared = processing("default")
    processing("default-2", JoobQ::Keys.processing("default-2", "host-1:42")) # another queue whose name starts the same

    reply = ApiSpec.get("/api/v1/jobs?state=processing&queue=default")
    jids(reply).sort.should eq([owned, leased, shared].sort)
    reply["total"].as_i.should eq(3)
    {owned, leased}.each { |jid| ApiSpec.get("/api/v1/jobs/#{jid}")["state"].as_s.should eq("processing") }
  end

  it "gives a queue only its own lists when another known queue's name extends it (default and default:x)" do
    browser = JoobQUI::Api::JobBrowser.new(ApiSpec.store.redis, JoobQUI::Api::StaticQueues.new({"default" => 1, "default:x" => 1}), JoobQ::DeadLetterQueue.new(ApiSpec.store.redis))
    mine = processing("default", JoobQ::Keys.processing("default", "host-1:42"))
    theirs = processing("default:x", JoobQ::Keys.processing("default:x", "host-1:42"))
    shared = processing("default:x")

    page = browser.page(JoobQUI::Api::JobState::Processing, "default", 0, 10)
    page.items.map(&.jid).should eq([mine])
    page.total.should eq(1)
    every = browser.page(JoobQUI::Api::JobState::Processing, nil, 0, 10)
    every.items.map(&.jid).sort.should eq([mine, theirs, shared].sort)
    every.total.should eq(3)
  end

  it "reads the processing lists with one SCAN pass per request, whatever the number of queues" do
    processing("default", JoobQ::Keys.processing("default", "host-1:42"))
    processing("mailers")
    before = scan_calls
    ApiSpec.get("/api/v1/jobs?state=processing")["total"].as_i.should eq(2)
    few = scan_calls - before
    # Eight more queues in the catalog must not add a SCAN: the cost no longer grows with their number.
    8.times do |i|
      ApiSpec.store.redis.hset(JoobQUI::Api::ObservedQueues::STATS, "extra-#{i}", "1") # a queue the catalog now knows
      processing("extra-#{i}")
    end
    before = scan_calls
    ApiSpec.get("/api/v1/jobs?state=processing")["total"].as_i.should eq(10)
    (scan_calls - before).should eq(few)
  end

  it "needs a known state, a queue for waiting jobs, and points to /dlq for dead ones" do
    ApiSpec.get("/api/v1/jobs").status.should eq(422)
    ApiSpec.get("/api/v1/jobs?state=nonsense").status.should eq(422)
    ApiSpec.get("/api/v1/jobs?state=waiting").status.should eq(422)
    ApiSpec.get("/api/v1/jobs?state=dead").status.should eq(422)
    ApiSpec.get("/api/v1/jobs?state=processing&queue=ghost").status.should eq(404)
  end

  it "finds a job by jid wherever it is, and says when it is not there" do
    ids = {waiting: waiting(1).first, processing: processing, delayed: delayed, retrying: retrying, dead: dead}

    ids.each do |state, jid|
      reply = ApiSpec.get("/api/v1/jobs/#{jid}")
      reply.status.should eq(200)
      reply["state"].as_s.should eq(state.to_s)
      reply["jid"].as_s.should eq(jid)
    end

    missing = ApiSpec.get("/api/v1/jobs/00000000-0000-0000-0000-000000000000")
    missing.status.should eq(404)
    missing["error"]["details"]["searched_all"].as_bool.should be_true
  end

  it "searches lists from the head, where workers take from, so what a list shows first is found first" do
    # Far more entries than the search may read, pushed after the target: the target is the next to run.
    target = waiting(1).first
    filler = Array.new(JoobQUI::Api::JobBrowser::SEARCH_CAP + 10) { |i| %({"jid":"filler-#{i}","queue":"default"}) }
    filler.each_slice(1_000) { |slice| ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), slice) }

    jids(ApiSpec.get("/api/v1/queues/default/jobs?limit=1")).should eq([target])
    ApiSpec.get("/api/v1/jobs/#{target}")["state"].as_s.should eq("waiting")
  end

  it "stops searching at the cap, says so, and does not call a job it never reached missing" do
    filler = Array.new(JoobQUI::Api::JobBrowser::SEARCH_CAP + 10) { |i| %({"jid":"filler-#{i}","queue":"default"}) }
    target = %({"jid":"deep-1","queue":"default"})
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), target) # the tail: the last place a search from the head reaches
    filler.each_slice(1_000) { |slice| ApiSpec.store.redis.lpush(JoobQ::Keys.queue("default"), slice) }

    reply = ApiSpec.get("/api/v1/jobs/deep-1")
    reply.status.should eq(404)
    reply["error"]["details"]["searched_all"].as_bool.should be_false

    outcome = ApiSpec.post("/api/v1/jobs/delete", {state: "waiting", queue: "default", jids: ["deep-1"]})
    outcome["unsearched"].as_a.map(&.as_s).should eq(["deep-1"])
    outcome["missing"].as_a.should be_empty
    ApiSpec.post("/api/v1/jobs/retry", {state: "waiting", queue: "default", jids: ["deep-1"]})["unsearched"].as_a.size.should eq(1)
    ApiSpec.store.queue_size("default").should eq(JoobQUI::Api::JobBrowser::SEARCH_CAP + 11)
  end

  it "returns a payload as parsed JSON and shortens one over the size cap" do
    big = {jid: "big-1", queue: "default", status: "Enqueued", args: "x" * 40_000, note: "short"}.to_json
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), big)

    item = ApiSpec.get("/api/v1/jobs/big-1")
    item["truncated"].as_bool.should be_true
    item["size"].as_i.should eq(big.bytesize)
    item["job"]["note"].as_s.should eq("short")
    item["job"]["args"].as_s.should contain("bytes omitted")

    small = waiting(1).first
    whole = ApiSpec.get("/api/v1/jobs/#{small}")
    whole["truncated"].as_bool.should be_false
    whole["job"]["queue"].as_s.should eq("default")
  end

  it "masks secret-looking keys at any depth, in lookups and lists, and leaves the rest" do
    payload = {jid: "sec-1", queue: "default", status: "Enqueued", user: "ada",
               args: {"Password" => "hunter2", "nested" => [{"api-key" => "k1", "ok" => 1}], "auth" => {"Authorization" => "Bearer abc"}},
               cookie: "session=xyz"}
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), payload.to_json)

    shown = ApiSpec.get("/api/v1/jobs/sec-1")["job"]
    shown["user"].as_s.should eq("ada")
    shown["args"]["Password"].as_s.should eq("[redacted]")
    shown["args"]["nested"][0]["api-key"].as_s.should eq("[redacted]")
    shown["args"]["nested"][0]["ok"].as_i.should eq(1)
    shown["args"]["auth"].as_s.should eq("[redacted]") # a key that says auth is masked whole
    shown["cookie"].as_s.should eq("[redacted]")
    ApiSpec.get("/api/v1/queues/default/jobs").body.should_not contain("hunter2")
    ApiSpec.get("/api/v1/jobs/sec-1").body.should_not contain("Bearer abc")
  end

  it "masks key=value secrets in the text of errors, on every surface" do
    job = ApiSpecJob.new("default")
    ApiSpec.store.move_to_dead_letter(job, "default")
    member = ApiSpec.store.redis.zrange(JoobQ::Keys::DEAD_LETTER, 0, -1).first.to_s
    parsed = JSON.parse(member).as_h.dup
    parsed["error"] = JSON.parse({message: %(login failed password=hunter2 for "api_key":"k-123"), backtrace: "at x token=tok9 y",
                                  system_context: {"env" => "SECRET_TOKEN=abc;HOME=/root"}}.to_json)
    ApiSpec.store.redis.del(JoobQ::Keys::DEAD_LETTER)
    ApiSpec.store.redis.zadd(JoobQ::Keys::DEAD_LETTER, Time.utc.to_unix_ms, JSON::Any.new(parsed).to_json)

    [ApiSpec.get("/api/v1/dlq"), ApiSpec.get("/api/v1/jobs/#{job.jid}"), ApiSpec.get("/api/v1/export/dlq?format=json"),
     ApiSpec.get("/api/v1/export/dlq")].each do |reply|
      %w[hunter2 k-123 tok9 abc;].each { |secret| reply.body.should_not contain(secret) }
      reply.body.should contain("[redacted]")
    end
    ApiSpec.get("/api/v1/dlq")["items"][0]["error"].as_s.should eq(%(login failed password=[redacted] for "api_key":"[redacted]"))
    ApiSpec.get("/api/v1/dlq")["items"][0]["job"]["error"]["system_context"]["env"].as_s.should eq("SECRET_TOKEN=[redacted];HOME=/root")
  end

  it "masks the raw copy of an unparseable job that dead-letter stubs keep as a string" do
    raw = %({"jid":"stub-1","password":"hunter2","args":{"token":"t0k"}, "note":"user=ada api_key=zzz"})
    stub = {jid: "stub-1", queue: "default", original_job_data: raw}.to_json
    JoobQ::DeadLetterQueue.add(ApiSpec.store.redis, Time.utc.to_unix_ms, [stub])

    [ApiSpec.get("/api/v1/dlq"), ApiSpec.get("/api/v1/jobs/stub-1"), ApiSpec.get("/api/v1/export/dlq?format=json")].each do |reply|
      reply.status.should eq(200)
      %w[hunter2 t0k zzz].each { |secret| reply.body.should_not contain(secret) }
      reply.body.should contain("[redacted]")
      reply.body.should contain("user=ada")
    end
  end

  it "masks credentials after an auth scheme and passwords in connection strings" do
    redact = ->(text : String) { JoobQUI::Api::JobPayload.redact_text(text) }
    redact.call("Authorization: Bearer abc.def-123 sent").should eq("Authorization: [redacted] sent")
    redact.call(%("authorization":"Basic dXNlcjpwYXNz")).should eq(%("authorization":"[redacted]"))
    redact.call("connect failed postgres://app:s3cret@db.internal:5432/main").should eq("connect failed postgres://app:[redacted]@db.internal:5432/main")
    redact.call("see https://example.com/a@b and mailto://x").should eq("see https://example.com/a@b and mailto://x")
  end

  it "masks a quoted value that is cut off before its closing quote, to the end of the text" do
    redact = ->(text : String) { JoobQUI::Api::JobPayload.redact_text(text) }
    redact.call(%(step_scheduled {"name":"x","api_token":"tok-live-ABCDEFGH)).should eq(%(step_scheduled {"name":"x","api_token":"[redacted]))
    redact.call(%(password: 'hunter2 and more)).should eq(%(password: '[redacted]))
    redact.call(%(history has {"input":{"secret" : "abc)).should eq(%(history has {"input":{"secret" : "[redacted]))
    redact.call(%(a closed one stays closed: {"token":"abc","name":"visible"})).should eq(%(a closed one stays closed: {"token":"[redacted]","name":"visible"}))
    redact.call(%(only a name: "token" and "x)).should eq(%(only a name: "token" and "x))
    redact.call(%({"api_token":"tok-live-#{"A" * 5000})).should_not contain("AAAAAAAAAA") # the cap is 2000, so the rest is cut off by the first match and the tail is a value too
  end

  it "masks long texts in linear time" do
    ["a" * 10_000, "password" * 1_250, "token=" * 1_600, "x." * 5_000, "\"" * 10_000, "token=\"" * 1_600, "token:'" + "'a" * 5_000].each do |text|
      elapsed = Time.measure { JoobQUI::Api::JobPayload.redact_text(text) }
      elapsed.should be < 1.second
    end
  end

  it "leaves ordinary text alone" do
    JoobQUI::Api::JobPayload.redact_text("Timeout after 30s calling tokenizer? no").should eq("Timeout after 30s calling tokenizer? no")
    JoobQUI::Api::JobPayload.redact_text("plain").should eq("plain")
  end

  it "skips stored values that are not jobs instead of failing the list" do
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), "not json")
    ApiSpec.store.redis.rpush(JoobQ::Keys.queue("default"), %({"no":"jid"}))
    id = waiting(1).first

    jids(ApiSpec.get("/api/v1/queues/default/jobs")).should eq([id])
  end

  it "runs delayed and retrying jobs now by putting them on their queue, once, and clears the retry lock" do
    one = delayed
    two = retrying
    stay = delayed
    ApiSpec.store.redis.set(JoobQ::Keys.retry_lock(two), "1")
    ApiSpec.store.redis.exists(JoobQ::Keys.retry_lock(two)).should eq(1)

    reply = ApiSpec.post("/api/v1/jobs/retry", {state: "delayed", jids: [one, two, "nope"]})
    reply.status.should eq(200)
    reply["succeeded"].as_i.should eq(2)
    reply["missing"].as_a.map(&.as_s).should eq(["nope"])
    reply["unsearched"].as_a.should be_empty

    ApiSpec.store.queue_size("default").should eq(2)
    ApiSpec.store.set_size(JoobQ::Keys::DELAYED_JOBS).should eq(1)
    ApiSpec.store.redis.exists(JoobQ::Keys.retry_lock(two)).should eq(0)
    jids(ApiSpec.get("/api/v1/queues/default/jobs")).sort.should eq([one, two].sort)
    ApiSpec.get("/api/v1/jobs/#{two}")["status"].as_s.should eq("Enqueued")
    ApiSpec.get("/api/v1/jobs/#{stay}")["state"].as_s.should eq("delayed")

    again = ApiSpec.post("/api/v1/jobs/retry", {state: "delayed", jids: [one]})
    again["succeeded"].as_i.should eq(0)
    again["missing"].as_a.size.should eq(1)
    ApiSpec.store.queue_size("default").should eq(2)
  end

  it "re-drives dead jobs through the same call and refuses to retry waiting or processing ones" do
    d = dead
    w = waiting(1).first
    p = processing

    ApiSpec.post("/api/v1/jobs/retry", {state: "dead", jids: [d]})["succeeded"].as_i.should eq(1)
    ApiSpec.store.queue_size("default").should eq(2)

    refused = ApiSpec.post("/api/v1/jobs/retry", {state: "waiting", queue: "default", jids: [w]})
    refused["succeeded"].as_i.should eq(0)
    refused["unsupported"].as_a.map(&.as_s).should eq([w])
    ApiSpec.post("/api/v1/jobs/retry", {state: "processing", jids: [p]})["unsupported"].as_a.size.should eq(1)
  end

  it "deletes jobs from each place and reports what it did to each jid" do
    w = waiting(2)
    p = processing
    s = delayed
    r = retrying
    d = dead

    ApiSpec.post("/api/v1/jobs/delete", {state: "waiting", queue: "default", jids: [w[0], "gone"]}).tap do |reply|
      reply["succeeded"].as_i.should eq(1)
      reply["missing"].as_a.map(&.as_s).should eq(["gone"])
    end
    held = ApiSpec.post("/api/v1/jobs/delete", {state: "processing", jids: [p]}) # a worker holds it and would put it back
    held["succeeded"].as_i.should eq(0)
    held["unsupported"].as_a.map(&.as_s).should eq([p])
    ApiSpec.get("/api/v1/jobs/#{p}")["state"].as_s.should eq("processing")
    ApiSpec.call("DELETE", "/api/v1/jobs/#{p}")["unsupported"].as_a.size.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: [s]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "retrying", jids: [r]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "dead", jids: [d]})["succeeded"].as_i.should eq(1)

    ApiSpec.store.queue_size("default").should eq(1)
    ApiSpec.get("/api/v1/jobs/#{w[1]}").status.should eq(200)
    [s, r, d].each { |jid| ApiSpec.get("/api/v1/jobs/#{jid}").status.should eq(404) }
  end

  it "retries and deletes a single job by jid without being told where it is" do
    s = delayed
    d = dead

    ApiSpec.post("/api/v1/jobs/#{s}/retry")["succeeded"].as_i.should eq(1)
    ApiSpec.get("/api/v1/jobs/#{s}")["state"].as_s.should eq("waiting")
    ApiSpec.call("DELETE", "/api/v1/jobs/#{d}")["succeeded"].as_i.should eq(1)
    ApiSpec.get("/api/v1/dlq")["items"].as_a.should be_empty
    ApiSpec.call("DELETE", "/api/v1/jobs/#{d}").status.should eq(404)
    ApiSpec.post("/api/v1/jobs/#{d}/retry").status.should eq(404)
  end

  it "will not push a job to a queue the console does not know, nor to a key that is not a list" do
    stray = %({"jid":"stray-1","queue":"somewhere:else","status":"Retrying"})
    clash = %({"jid":"clash-1","queue":"#{JoobQ::Keys::DELAYED_JOBS}","status":"Retrying"})
    broken = %({"jid":"broken-1","queue":"default","status":"Retrying"})
    ApiSpec.store.redis.hset(JoobQ::Keys.queue("default"), "x", "1") # a known queue whose list is some other kind of key
    [stray, clash, broken].each { |member| ApiSpec.store.redis.zadd(JoobQ::Keys::DELAYED_JOBS, Time.utc.to_unix_ms + 60_000, member) }

    reply = ApiSpec.post("/api/v1/jobs/retry", {state: "retrying", jids: ["stray-1", "clash-1", "broken-1"]})
    reply.status.should eq(200)
    reply["succeeded"].as_i.should eq(0)
    reply["unsupported"].as_a.map(&.as_s).sort.should eq(["broken-1", "clash-1", "stray-1"])
    ApiSpec.store.redis.exists("somewhere:else").should eq(0)
    ApiSpec.store.set_size(JoobQ::Keys::DELAYED_JOBS).should eq(3)
  end

  it "pages retrying jobs by position in the delayed set, without rereading from the start" do
    ids = [] of String
    3.times do
      delayed
      ids << retrying
    end

    first = ApiSpec.get("/api/v1/jobs?state=retrying&limit=2")
    jids(first).size.should eq(2)
    second = ApiSpec.get("/api/v1/jobs?state=retrying&limit=2&cursor=#{first["next_cursor"].as_s}")
    (jids(first) + jids(second)).sort.should eq(ids.sort)
    second["next_cursor"].raw.should be_nil
  end

  it "refuses a queue filter on lists of the shared delayed set" do
    ApiSpec.get("/api/v1/jobs?state=delayed&queue=default").status.should eq(400)
    ApiSpec.get("/api/v1/jobs?state=retrying&queue=default").status.should eq(400)
    ApiSpec.get("/api/v1/jobs?state=processing&queue=default").status.should eq(200)
  end

  it "gives each place its own share of the search, so a huge delayed set cannot starve the rest" do
    held = processing
    waits = waiting(1).first
    ApiSpec.store.redis.pipelined do |pipe|
      (JoobQUI::Api::JobBrowser::SEARCH_CAP + 5_000).times { |i| pipe.zadd(JoobQ::Keys::DELAYED_JOBS, 1_000 + i, %({"jid":"later-#{i}","queue":"default"})) }
    end

    ApiSpec.get("/api/v1/jobs/#{held}")["state"].as_s.should eq("processing")
    ApiSpec.get("/api/v1/jobs/#{waits}")["state"].as_s.should eq("waiting")
    far = ApiSpec.get("/api/v1/jobs/later-#{JoobQUI::Api::JobBrowser::SEARCH_CAP + 4_000}") # past the delayed set's share
    far.status.should eq(404)
    far["error"]["details"]["searched_all"].as_bool.should be_false
  end

  it "looks jobs up again after Redis forgot its scripts" do
    id = waiting(1).first
    ApiSpec.get("/api/v1/jobs/#{id}").status.should eq(200)

    ApiSpec.store.redis.script_flush

    ApiSpec.get("/api/v1/jobs/#{id}").status.should eq(200)
    ApiSpec.post("/api/v1/jobs/retry", {state: "delayed", jids: [delayed]})["succeeded"].as_i.should eq(1)
  end

  it "acts on where a job really is, whichever of the delayed states the caller named" do
    plain = delayed
    again = retrying

    ApiSpec.post("/api/v1/jobs/delete", {state: "retrying", jids: [plain]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: [again]})["succeeded"].as_i.should eq(1)
    ApiSpec.store.set_size(JoobQ::Keys::DELAYED_JOBS).should eq(0)
  end

  it "validates bulk bodies" do
    ApiSpec.post("/api/v1/jobs/delete", {jids: ["a"]}).status.should eq(422)                   # no state
    ApiSpec.post("/api/v1/jobs/delete", {state: "waiting", jids: ["a"]}).status.should eq(422) # waiting needs a queue
    ApiSpec.post("/api/v1/jobs/delete", {state: "waiting", queue: "ghost", jids: ["a"]}).status.should eq(404)
    ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: [] of String}).status.should eq(422)
    ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: [1]}).status.should eq(422)
    ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: Array.new(501) { |i| "j#{i}" }}).status.should eq(422)
    ApiSpec.post("/api/v1/jobs/retry", {state: "delayed", jids: ["x" * 200]}).status.should eq(422)
  end

  it "lets a viewer read jobs but not change them" do
    id = delayed
    ApiSpec.browser.user = "vera@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Viewer
    cookie = {} of String => String

    ApiSpec.get("/api/v1/jobs?state=delayed", headers: cookie).status.should eq(200)
    ApiSpec.get("/api/v1/jobs/#{id}", headers: cookie).status.should eq(200)

    [ApiSpec.post("/api/v1/jobs/retry", {state: "delayed", jids: [id]}, headers: cookie),
     ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: [id]}, headers: cookie),
     ApiSpec.post("/api/v1/jobs/#{id}/retry", headers: cookie),
     ApiSpec.call("DELETE", "/api/v1/jobs/#{id}", headers: cookie)].each do |reply|
      reply.status.should eq(403)
      reply["error"]["code"].as_s.should eq("forbidden_role")
    end
    ApiSpec.store.set_size(JoobQ::Keys::DELAYED_JOBS).should eq(1)
  end
end
