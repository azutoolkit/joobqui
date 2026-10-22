require "./support"

private def dead(count : Int32, queue = "default") : Array(String)
  Array.new(count) do
    job = ApiSpecJob.new(queue)
    ApiSpec.store.move_to_dead_letter(job, queue)
    job.jid.to_s
  end
end

describe "dead-letter API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "pages newest first with an opaque cursor, and says when there is no more" do
    dead(5)

    first = ApiSpec.get("/api/v1/dlq?limit=2")
    first["items"].as_a.size.should eq(2)
    cursor = first["next_cursor"].as_s

    second = ApiSpec.get("/api/v1/dlq?limit=2&cursor=#{cursor}")
    second["items"].as_a.size.should eq(2)
    last = ApiSpec.get("/api/v1/dlq?limit=2&cursor=#{second["next_cursor"].as_s}")
    last["items"].as_a.size.should eq(1)
    last["next_cursor"].raw.should be_nil

    seen = [first, second, last].flat_map { |page| page["items"].as_a.map { |e| e["jid"].as_s } }
    seen.uniq.size.should eq(5)
    first["items"][0]["redrivable"].as_bool.should be_true
    first["items"][0]["error"]?.should_not be_nil
  end

  it "filters by queue and rejects an unknown one or a bad cursor" do
    dead(2, "default")
    dead(1, "mailers")

    ApiSpec.get("/api/v1/dlq?queue=mailers")["items"].as_a.size.should eq(1)
    ApiSpec.get("/api/v1/dlq?queue=ghost").status.should eq(404)
    ApiSpec.get("/api/v1/dlq?cursor=%25%25").status.should eq(422)
    ApiSpec.get("/api/v1/dlq?cursor=#{Base64.urlsafe_encode("o:2147483647", padding: false)}").status.should eq(422)
  end

  it "re-drives selected jobs back onto their queue, exactly once" do
    jids = dead(3)

    reply = ApiSpec.post("/api/v1/dlq/redrive", {jids: jids.first(2)})

    reply.status.should eq(200)
    reply["succeeded"].as_i.should eq(2)
    ApiSpec.store.queue_size("default").should eq(2)
    ApiSpec.get("/api/v1/dlq")["items"].as_a.size.should eq(1)

    again = ApiSpec.post("/api/v1/dlq/redrive", {jids: jids.first(2)})
    again["succeeded"].as_i.should eq(0)
    again["missing"].as_a.size.should eq(2)
    ApiSpec.store.queue_size("default").should eq(2)
  end

  it "purges selected jobs, or everything for a queue" do
    keep = dead(2, "mailers")
    jids = dead(3, "default")

    ApiSpec.post("/api/v1/dlq/purge", {jids: [jids[0]]})["succeeded"].as_i.should eq(1)
    ApiSpec.post("/api/v1/dlq/purge", {queue: "default", all: true})["succeeded"].as_i.should eq(2)

    remaining = ApiSpec.get("/api/v1/dlq")["items"].as_a.map { |e| e["jid"].as_s }
    remaining.sort.should eq(keep.sort)
  end

  it "will not widen a purge-all by a mistyped queue" do
    dead(2, "default")

    [{all: true, queue: 123}, {all: true, queue: ["default"]}, {all: true, queue: {} of String => String}].each do |body|
      ApiSpec.post("/api/v1/dlq/purge", body).status.should eq(422)
    end
    ApiSpec.post("/api/v1/dlq/purge", {all: true, queue: "ghost"}).status.should eq(404)
    ApiSpec.get("/api/v1/dlq")["items"].as_a.size.should eq(2)

    ApiSpec.post("/api/v1/dlq/purge", {all: true, queue: nil})["succeeded"].as_i.should eq(2) # null means every queue
  end

  it "validates the list of jids" do
    [{jids: [] of String}, {jids: "x"}, {jids: [1]}, {jids: Array.new(501) { "j" }}, {} of String => String].each do |body|
      ApiSpec.post("/api/v1/dlq/redrive", body).status.should eq(422)
    end
  end
end
