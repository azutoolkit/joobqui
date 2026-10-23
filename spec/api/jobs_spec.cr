require "./support"

private def waiting(count : Int32, queue = "default") : Array(String)
  Array.new(count) { ApiSpec.store.enqueue(ApiSpecJob.new(queue)) }
end

private def processing(queue = "default") : String
  job = ApiSpecJob.new(queue)
  ApiSpec.store.redis.lpush("joobq:processing:#{queue}", job.to_json)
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
    jids(first).should eq(ids.reverse.first(2)) # workers take from the tail, so the newest push runs first
    first["total"].as_i.should eq(5)
    first["items"][0]["state"].as_s.should eq("waiting")
    first["items"][0]["queue"].as_s.should eq("default")
    first["items"][0]["job"]["jid"].as_s.should eq(ids.last)

    second = ApiSpec.get("/api/v1/queues/default/jobs?limit=2&cursor=#{first["next_cursor"].as_s}")
    last = ApiSpec.get("/api/v1/queues/default/jobs?limit=2&cursor=#{second["next_cursor"].as_s}")
    (jids(first) + jids(second) + jids(last)).should eq(ids.reverse)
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

  it "stops searching at the cap and says so" do
    target = waiting(1).first
    # More entries than the search may read, pushed after the target so it sits beyond the cap in the list's order.
    filler = Array.new(JoobQUI::Api::JobBrowser::SEARCH_CAP + 10) { |i| %({"jid":"filler-#{i}","queue":"default"}) }
    filler.each_slice(1_000) { |slice| ApiSpec.store.redis.lpush("default", slice) }

    reply = ApiSpec.get("/api/v1/jobs/#{target}")
    reply.status.should eq(404)
    reply["error"]["details"]["searched_all"].as_bool.should be_false
  end

  it "returns a payload as parsed JSON and shortens one over the size cap" do
    big = {jid: "big-1", queue: "default", status: "Enqueued", args: "x" * 40_000, note: "short"}.to_json
    ApiSpec.store.redis.rpush("default", big)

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

  it "passes payloads through the one redaction hook" do
    JoobQUI::Api::JobPayload.redact(JSON.parse(%({"password":"hunter2"}))).should eq(JSON.parse(%({"password":"hunter2"})))
  end

  it "skips stored values that are not jobs instead of failing the list" do
    ApiSpec.store.redis.rpush("default", "not json")
    ApiSpec.store.redis.rpush("default", %({"no":"jid"}))
    id = waiting(1).first

    jids(ApiSpec.get("/api/v1/queues/default/jobs")).should eq([id])
  end

  it "runs delayed and retrying jobs now by putting them on their queue, once" do
    one = delayed
    two = retrying
    stay = delayed

    reply = ApiSpec.post("/api/v1/jobs/retry", {state: "delayed", jids: [one, two, "nope"]})
    reply.status.should eq(200)
    reply["succeeded"].as_i.should eq(2)
    reply["missing"].as_a.map(&.as_s).should eq(["nope"])

    ApiSpec.store.queue_size("default").should eq(2)
    ApiSpec.store.set_size("joobq:delayed_jobs").should eq(1)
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
    ApiSpec.post("/api/v1/jobs/delete", {state: "processing", jids: [p]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "delayed", jids: [s]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "retrying", jids: [r]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/jobs/delete", {state: "dead", jids: [d]})["succeeded"].as_i.should eq(1)

    ApiSpec.store.queue_size("default").should eq(1)
    ApiSpec.get("/api/v1/jobs/#{w[1]}").status.should eq(200)
    [p, s, r, d].each { |jid| ApiSpec.get("/api/v1/jobs/#{jid}").status.should eq(404) }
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
    ApiSpec.store.set_size("joobq:delayed_jobs").should eq(1)
  end
end
