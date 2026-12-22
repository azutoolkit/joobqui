require "../../src/joobqui"
require "../api/support"

KEY_A = "a1:#{"00112233445566778899aabbccddeeff" * 2}"
KEY_B = "b2:#{Base64.strict_encode(Bytes.new(32) { |i| (i + 1).to_u8 })}"

# A job of our own for the worker runs: `SealedEmailJob` would send mail. It sits in a queue the API specs know.
class SealedSpecJob
  include JoobQ::Job

  @queue = "default"
  @retries = 0

  @@lock = Sync::Mutex.new
  @@performed = [] of String

  # Written by the worker's fiber, read by the spec's: always under the lock.
  def self.performed : Array(String)
    @@lock.synchronize { @@performed.dup }
  end

  def self.record(value : String) : Nil
    @@lock.synchronize { @@performed << value }
  end

  def self.forget : Nil
    @@lock.synchronize { @@performed.clear }
  end

  property order_id : Int32 = 0
  encrypted_property card_token : String = "", job_name: "SealedSpecJob"

  def initialize
  end

  def initialize(@order_id : Int32, @card_token : String)
  end

  def perform
    SealedSpecJob.record(card_token)
  end
end

private def with_keys(*entries : String, &)
  JoobQ.config.payload_keys = nil
  JoobQ.config.payload_encryption entries.first, entries.skip(1).to_a
  yield
ensure
  JoobQ.config.payload_keys = nil
end

# Every value Redis holds, as text.
private def redis_dump : String
  redis = ApiSpec.store.redis
  String.build do |io|
    redis.keys("*").each do |key|
      key = key.to_s
      case redis.type(key)
      when "list"   then redis.lrange(key, 0, -1).each { |v| io << v.to_s << '\n' }
      when "zset"   then redis.zrange(key, 0, -1).each { |v| io << v.to_s << '\n' }
      when "hash"   then redis.hgetall(key).each { |v| io << v.to_s << '\n' }
      when "string" then io << redis.get(key).to_s << '\n'
      end
    end
  end
end

# `terminate` does not wait: the worker may still be finishing a job, and a spec that went on to change the keys would
# change them under it.
private def stop(worker : JoobQ::Worker(SealedSpecJob)) : Nil
  worker.terminate
  stopped = eventually { !worker.running? && ApiSpec.store.processing_queue_size("default") == 0 }
  stopped.should be_true
end

private def eventually(timeout : Time::Span = 5.seconds, &) : Bool
  deadline = Time.instant + timeout
  until (ok = yield) || Time.instant >= deadline
    sleep 20.milliseconds
  end
  !!ok
end

# `jobs/sealed_email_job.cr` seals `email` and `note` with the library's `encrypted_property`, and leaves `template` as it is.
describe "payload encryption" do
  describe SealedEmailJob do
    it "writes sealed properties and reads them back, with the class name pinned in the stored value" do
      with_keys(KEY_A) do
        json = SealedEmailJob.new("ada@example.com", "welcome", "call her at 555-0100").to_json

        json.should_not contain("ada@example.com")
        json.should_not contain("555-0100")
        stored = JSON.parse(json)
        stored["template"].as_s.should eq("welcome")
        stored["queue"].as_s.should eq("sealed_email")
        stored["email"].as_s.should start_with("jqe1:a1:")
        JoobQ::Encryption.open(stored["email"].as_s, "SealedEmailJob", "email").should eq("ada@example.com")
        expect_raises(JoobQ::Encryption::Error, /could not be opened/) { JoobQ::Encryption.open(stored["email"].as_s, "SealedEmailJob", "note") }

        again = SealedEmailJob.from_json(json)
        again.email.should eq("ada@example.com")
        again.note.should eq("call her at 555-0100")
      end
    end

    it "is registered for queues and for schedules, and a schedule's arguments become a sealed job" do
      JoobQUI::Schedules::JobTypes.registered?("SealedEmailJob").should be_true
      JoobQUI::Schedules::JobTypes.encrypted?("SealedEmailJob").should be_true
      JoobQUI::Schedules::JobTypes.encrypted?("EmailJob").should be_false
      JoobQUI::Schedules::JobTypes.keys("SealedEmailJob").should contain("email")
      JoobQ::QueueFactory.create_queue("sealed_email_spec", "SealedEmailJob", 1).job_type.should eq("SealedEmailJob")

      with_keys(KEY_A) do
        job = JoobQUI::Schedules::JobTypes.build("SealedEmailJob", {"email" => JSON::Any.new("ada@example.com")}).as(SealedEmailJob)
        job.email.should eq("ada@example.com")
        job.to_json.should_not contain("ada@example.com")
      end
    end

    it "is refused without a key, so a missing variable never writes plain text" do
      JoobQ.config.payload_keys = nil
      saved = {ENV.delete("JOOBQ_PAYLOAD_KEYS"), ENV.delete("JOOBQ_PAYLOAD_KEY")}
      JoobQ::Encryption.reset_env_keys
      begin
        expect_raises(JoobQ::Encryption::ConfigurationError, /no payload encryption key/) { SealedEmailJob.new("a@b.c").to_json }
      ensure
        ENV["JOOBQ_PAYLOAD_KEYS"] = saved[0] if saved[0]
        ENV["JOOBQ_PAYLOAD_KEY"] = saved[1] if saved[1]
        JoobQ::Encryption.reset_env_keys
      end
    end
  end

  describe JoobQUI::PayloadKeys do
    it "reads JOOBQUI_PAYLOAD_KEYS, falls back to JOOBQUI_PAYLOAD_KEY, and prefers the list" do
      JoobQUI::PayloadKeys.from_env({} of String => String).should be_nil
      JoobQUI::PayloadKeys.from_env({"JOOBQUI_PAYLOAD_KEYS" => "  "}).should be_nil

      list = JoobQUI::PayloadKeys.from_env({"JOOBQUI_PAYLOAD_KEYS" => "#{KEY_B}, #{KEY_A}", "JOOBQUI_PAYLOAD_KEY" => "z9:#{"ab" * 32}"}).not_nil!
      list.current_id.should eq("b2")
      list.ids.should eq(%w[b2 a1])

      single = JoobQUI::PayloadKeys.from_env({"JOOBQUI_PAYLOAD_KEY" => KEY_A}).not_nil!
      single.current_id.should eq("a1")
      # a bare key (no id) is accepted by the library; the old helper insisted on an id
      JoobQUI::PayloadKeys.from_env({"JOOBQUI_PAYLOAD_KEY" => "ab" * 32}).not_nil!.current_id.should eq("default")
    end

    it "hands the keys to the library, so a job sealed here opens with the same entries elsewhere" do
      begin
        JoobQ.config.payload_keys = nil
        JoobQUI::PayloadKeys.apply({"JOOBQUI_PAYLOAD_KEY" => KEY_A}).should be_true
        sealed = JSON.parse(SealedEmailJob.new("x@y.z").to_json)["email"].as_s
        sealed.should start_with("jqe1:a1:")
        JoobQUI::PayloadKeys.apply({} of String => String).should be_false
      ensure
        JoobQ.config.payload_keys = nil
      end
    end

    it "refuses plain-text payloads in workers by default, and allows them only when asked" do
      JoobQUI::PayloadKeys.plaintext_allowed?({} of String => String).should be_false
      %w[1 true TRUE yes on].each { |on| JoobQUI::PayloadKeys.plaintext_allowed?({"JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS" => on}).should be_true }
      %w[0 false no off maybe].each { |off| JoobQUI::PayloadKeys.plaintext_allowed?({"JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS" => off}).should be_false }

      before = JoobQ.config.allow_plaintext_payloads?
      begin
        JoobQUI::PayloadKeys.apply({"JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS" => "true"})
        JoobQ.config.allow_plaintext_payloads?.should be_true
        JoobQUI::PayloadKeys.apply({} of String => String)
        JoobQ.config.allow_plaintext_payloads?.should be_false
      ensure
        JoobQ.config.allow_plaintext_payloads = before
      end
    end

    it "counts the jobs of schedulers as well as of queues, so a schedule of an encrypted class needs a key too" do
      yaml = <<-YAML
        joobq:
          schedulers:
            - timezone: "UTC"
              cron_jobs:
                - pattern: "0 8 * * *"
                  job: "SealedEmailJob"
              recurring_jobs:
                - interval: "90 seconds"
                  job: "EmailJob"
        YAML
      config = JoobQ::ConfigMapper.map_to_configure(YAML.parse(yaml))
      types = JoobQUI::PayloadKeys.configured_job_types(config)
      types.should contain("SealedEmailJob")
      types.should contain("EmailJob")

      JoobQ.config.payload_keys = nil
      saved = {ENV.delete("JOOBQ_PAYLOAD_KEYS"), ENV.delete("JOOBQ_PAYLOAD_KEY")}
      JoobQ::Encryption.reset_env_keys
      begin
        text, malformed = JoobQUI::PayloadKeys.problem(types, {} of String => String).not_nil!
        malformed.should be_false
        text.should contain("SealedEmailJob has encrypted properties and a queue or schedule uses it")
        JoobQUI::PayloadKeys.problem(types, {"JOOBQUI_PAYLOAD_KEYS" => KEY_A}).should be_nil
        JoobQ.config.payload_keys.should be_nil # asking does not configure anything
      ensure
        ENV["JOOBQ_PAYLOAD_KEYS"] = saved[0] if saved[0]
        ENV["JOOBQ_PAYLOAD_KEY"] = saved[1] if saved[1]
        JoobQ::Encryption.reset_env_keys
      end
    end

    it "names the variable and never the key when a value is malformed" do
      short = "k:#{Base64.strict_encode(Bytes.new(16, 1_u8))}"
      error = expect_raises(JoobQ::Encryption::ConfigurationError, /JOOBQUI_PAYLOAD_KEY: key "k" must be 32 bytes/) do
        JoobQUI::PayloadKeys.from_env({"JOOBQUI_PAYLOAD_KEY" => short})
      end
      error.message.to_s.should_not contain(short.partition(':')[2])
      expect_raises(JoobQ::Encryption::ConfigurationError, /JOOBQUI_PAYLOAD_KEYS/) { JoobQUI::PayloadKeys.from_env({"JOOBQUI_PAYLOAD_KEYS" => "nope:!!"}) }
    end

    it "reports a queue of an encrypted job class without a key, and a malformed key, as problems" do
      JoobQ.config.payload_keys = nil
      saved = {ENV.delete("JOOBQ_PAYLOAD_KEYS"), ENV.delete("JOOBQ_PAYLOAD_KEY")}
      JoobQ::Encryption.reset_env_keys
      begin
        none = {} of String => String
        JoobQUI::PayloadKeys.problem(%w[EmailJob TestJob], none).should be_nil
        JoobQUI::PayloadKeys.problem([] of String, none).should be_nil

        text, malformed = JoobQUI::PayloadKeys.problem(%w[EmailJob SealedEmailJob], none).not_nil!
        malformed.should be_false
        text.should contain("SealedEmailJob has encrypted properties")
        text.should contain("JOOBQUI_PAYLOAD_KEYS")

        JoobQUI::PayloadKeys.problem(%w[SealedEmailJob], {"JOOBQUI_PAYLOAD_KEYS" => KEY_A}).should be_nil

        text, malformed = JoobQUI::PayloadKeys.problem(%w[SealedEmailJob], {"JOOBQUI_PAYLOAD_KEY" => "a1:short"}).not_nil!
        malformed.should be_true
        text.should contain("JOOBQUI_PAYLOAD_KEY")
        text.should_not contain("short" * 2)
      ensure
        JoobQ.config.payload_keys = nil
        ENV["JOOBQ_PAYLOAD_KEYS"] = saved[0] if saved[0]
        ENV["JOOBQ_PAYLOAD_KEY"] = saved[1] if saved[1]
        JoobQ::Encryption.reset_env_keys
      end
    end

    it "accepts the library's own variable as the source of keys for a queue check" do
      JoobQ.config.payload_keys = nil
      JoobQ::Encryption.reset_env_keys
      saved = ENV["JOOBQ_PAYLOAD_KEY"]?
      ENV["JOOBQ_PAYLOAD_KEY"] = KEY_A
      begin
        JoobQUI::PayloadKeys.problem(%w[SealedEmailJob], {} of String => String).should be_nil
      ensure
        saved ? (ENV["JOOBQ_PAYLOAD_KEY"] = saved) : ENV.delete("JOOBQ_PAYLOAD_KEY")
        JoobQ::Encryption.reset_env_keys
      end
    end
  end

  describe "in the console" do
    it "shows a sealed property as [encrypted], whatever its name, and masks other secrets as before" do
      with_keys(KEY_A) do
        job = JSON.parse(SealedEmailJob.new("ada@example.com", "welcome", "note").to_json).as_h
        job["api_token"] = JSON::Any.new("hunter2")
        shown = JoobQUI::Api::JobPayload.redact(JSON::Any.new(job))

        shown["email"].as_s.should eq("[encrypted]")
        shown["note"].as_s.should eq("[encrypted]")
        shown["template"].as_s.should eq("welcome")
        shown["api_token"].as_s.should eq("[redacted]")
        shown.to_json.should_not contain("jqe1")

        sealed = JoobQ::Encryption.seal("p", "J", "password")
        JoobQUI::Api::JobPayload.redact(JSON.parse(%({"password":"#{sealed}"})))["password"].as_s.should eq("[encrypted]")
      end
    end

    it "hides a sealed value inside nested data and error texts, without a key being configured" do
      sealed = with_keys(KEY_A) { JoobQ::Encryption.seal("x", "J", "f") }
      JoobQ.config.payload_keys = nil
      nested = JoobQUI::Api::JobPayload.redact(JSON.parse(%({"args":[{"v":"#{sealed}"},"#{sealed}"],"error":{"message":"bad input #{sealed} at step 2"}})))
      nested.to_json.should_not contain("jqe1")
      nested["args"][0]["v"].as_s.should eq("[encrypted]")
      nested["error"]["message"].as_s.should eq("bad input [encrypted] at step 2")
      JoobQUI::Api::JobPayload.redact_text("quoted #{sealed}.").should eq("quoted [encrypted].")
      JoobQUI::Api::JobPayload.redact_text("token=#{sealed}").should eq("token=[redacted]") # the secret-looking name still wins over a marker
    end

    it "does not show ciphertext it cannot be sure of: damaged or foreign-keyed values are markers too, and long payloads stay short" do
      sealed = with_keys(KEY_A) { JoobQ::Encryption.seal("x" * 4000, "J", "f") }
      JoobQUI::Api::JobPayload.redact(JSON.parse(%({"a":"jqe1:zz","b":"jqe1:a1:AAAA","c":"#{sealed}"}))).to_json.should eq(%({"a":"[encrypted]","b":"[encrypted]","c":"[encrypted]"}))

      shown, truncated = JoobQUI::Api::JobPayload.shown(JSON.parse(%({"jid":"j","c":"#{sealed}","d":"#{"y" * 600}"})), 20_000)
      truncated.should be_true
      shown["c"].as_s.should eq("[encrypted]")
      shown["d"].as_s.should contain("bytes omitted")
    end

    it "leaves ordinary text that merely starts like a sealed value alone" do
      JoobQUI::Api::JobPayload.redact_text("see jqe1: docs").should eq("see jqe1: docs")
      JoobQUI::Api::JobPayload.redact(JSON.parse(%({"note":"jqe1 is a prefix"})))["note"].as_s.should eq("jqe1 is a prefix")
    end

    it "shows the library's decryption messages as they are, even for a property named like a secret" do
      [
        %(Job payload could not be decrypted: ChargeJob.card_token: the sealed value is damaged),
        %(Job payload could not be decrypted: ChargeJob.password was sealed with key "a1", which is not configured),
        %(Job payload could not be decrypted: ChargeJob.api_key could not be opened: wrong key, other class or property, or altered),
        %(Job payload could not be decrypted: ChargeJob.token is not a sealed value),
        %(Job payload could not be decrypted: Billing::ChargeJob.card_token: the sealed value is damaged),
        %(Job payload could not be decrypted: Billing::ChargeJob.password is not encrypted and plain payloads are not allowed),
      ].each { |message| JoobQUI::Api::JobPayload.redact_text(message).should eq(message) }

      # joobq 0.7 ends the message with its diagnostic code (`JoobQ::Coded`): the same shapes with that suffix
      [
        %(Job payload could not be decrypted: ChargeJob.card_token: the sealed value is damaged [JQ-401] https://joobq.io/errors/JQ-401),
        %(Job payload could not be decrypted: ChargeJob.api_key could not be opened: wrong key, other class or property, or altered [JQ-401] https://joobq.io/errors/JQ-401),
        %(Job payload could not be decrypted: ChargeJob.token is not a sealed value [JQ-401] https://joobq.io/errors/JQ-401),
        %(Job payload could not be decrypted: ChargeJob.password was sealed with key "a1", which is not configured [JQ-401] https://joobq.io/errors/JQ-401),
        %(Job payload could not be decrypted: Billing::ChargeJob.password is not encrypted and plain payloads are not allowed [JQ-401] https://joobq.io/errors/JQ-401),
      ].each { |message| JoobQUI::Api::JobPayload.redact_text(message).should eq(message) }
      suffixed = "Job payload could not be decrypted: x.y could not be opened: wrong key; password=hunter2 [JQ-401] https://joobq.io/errors/JQ-401"
      JoobQUI::Api::JobPayload.redact_text(suffixed).should_not contain("hunter2")

      # the same suffix with the address of the code's entry on the documentation's error-code page
      moved = "https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-401"
      [
        %(Job payload could not be decrypted: ChargeJob.card_token: the sealed value is damaged [JQ-401] #{moved}),
        %(Job payload could not be decrypted: ChargeJob.password was sealed with key "a1", which is not configured [JQ-401] #{moved}),
      ].each { |message| JoobQUI::Api::JobPayload.redact_text(message).should eq(message) }
      JoobQUI::Api::JobPayload.redact_text("Job payload could not be decrypted: x.y could not be opened: wrong key; password=hunter2 [JQ-401] #{moved}").should_not contain("hunter2")

      # only those exact shapes: a text that merely begins like one is masked as any other text
      trick = "Job payload could not be decrypted: x.y could not be opened: wrong key; password=hunter2"
      JoobQUI::Api::JobPayload.redact_text(trick).should_not contain("hunter2")
      JoobQUI::Api::JobPayload.redact_text(%(Job payload could not be decrypted: token=abc123)).should_not contain("abc123")
    end
  end

  describe "through Redis and the API" do
    before_each do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
      SealedSpecJob.forget
      JoobQ.config.allow_plaintext_payloads = false # as start-up sets it
    end

    after_each { JoobQ.config.payload_keys = nil }

    it "does not run a job whose encrypted property was written in plain text, unless that is allowed" do
      with_keys(KEY_A) do
        plain = -> { %({"jid":"#{UUID.random}","queue":"default","status":"Enqueued","retries":0,"max_retries":0,"order_id":9,"card_token":"planted-plain-token"}) }
        ApiSpec.store.redis.lpush(JoobQ::Keys.queue("default"), plain.call)

        queue = JoobQ::Queue(SealedSpecJob).new("default", 1)
        worker = JoobQ::Worker(SealedSpecJob).new(1, Channel(Nil).new, queue)
        begin
          worker.run
          eventually { JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count == 1 }.should be_true
        ensure
          stop(worker)
        end
        SealedSpecJob.performed.should be_empty
        redis_dump.should_not contain("planted-plain-token") # the dead letter is a stub without the payload

        JoobQUI::PayloadKeys.apply({"JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS" => "true"})
        begin
          ApiSpec.store.redis.lpush(JoobQ::Keys.queue("default"), plain.call)
          worker = JoobQ::Worker(SealedSpecJob).new(2, Channel(Nil).new, queue)
          begin
            worker.run
            eventually { SealedSpecJob.performed.size == 1 }.should be_true
          ensure
            stop(worker)
          end
          SealedSpecJob.performed.should eq(["planted-plain-token"])
        ensure
          JoobQUI::PayloadKeys.apply({} of String => String)
        end
      end
    end

    it "keeps the plain text out of Redis, shows [encrypted] in jobs, and lets a real worker perform the plain values" do
      with_keys(KEY_A) do
        ApiSpec.store.enqueue(SealedSpecJob.new(7, "card-4242-secret"))
        redis_dump.should_not contain("card-4242-secret")

        listed = ApiSpec.get("/api/v1/queues/default/jobs")
        listed.status.should eq(200)
        item = listed["items"][0]
        item["job"]["card_token"].as_s.should eq("[encrypted]")
        item["job"]["order_id"].as_i.should eq(7)
        listed.body.should_not contain("card-4242-secret")
        listed.body.should_not contain("jqe1")

        queue = JoobQ::Queue(SealedSpecJob).new("default", 1)
        done = Channel(Nil).new
        worker = JoobQ::Worker(SealedSpecJob).new(1, done, queue)
        begin
          worker.run
          eventually { SealedSpecJob.performed.size == 1 }.should be_true
        ensure
          stop(worker)
        end
        SealedSpecJob.performed.should eq(["card-4242-secret"])
        redis_dump.should_not contain("card-4242-secret")
      end
    end

    it "dead-letters a job whose key is gone with the library's message, shown unmangled with the payload still [encrypted], in the list, the export and the stream" do
      with_keys(KEY_A) { ApiSpec.store.enqueue(SealedSpecJob.new(8, "card-1111-secret")) }

      with_keys(KEY_B) do # the key that sealed the job is gone
        queue = JoobQ::Queue(SealedSpecJob).new("default", 1)
        done = Channel(Nil).new
        worker = JoobQ::Worker(SealedSpecJob).new(1, done, queue)
        begin
          worker.run
          eventually { JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count == 1 }.should be_true
        ensure
          stop(worker)
        end
        SealedSpecJob.performed.should be_empty

        dead = ApiSpec.get("/api/v1/dlq")
        dead.status.should eq(200)
        entry = dead["items"][0]
        # joobq 0.7 ends its own coded errors with ` [JQ-n] <url>`
        entry["error"].as_s.should eq(%(Job payload could not be decrypted: SealedSpecJob.card_token was sealed with key "a1", which is not configured [JQ-401] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-401))
        entry["job"]["card_token"].as_s.should eq("[encrypted]")
        entry["redrivable"].as_bool.should be_true
        dead.body.should_not contain("card-1111-secret")
        dead.body.should_not contain("jqe1")

        exported = ApiSpec.get("/api/v1/export/dlq?format=json")
        exported.body.should contain("[encrypted]")
        exported.body.should_not contain("jqe1")
        csv = ApiSpec.get("/api/v1/export/dlq?format=csv")
        csv.body.should_not contain("jqe1")
        csv.body.should_not contain("card-1111-secret")

        raw = ApiSpec.store.redis.zrange(JoobQ::Keys::DEAD_LETTER, 0, -1).first.to_s
        JoobQUI::Api::Stream::Wire.data_of("job.dead", raw).should_not contain("jqe1")
        JoobQUI::Api::Stream::Wire.data_of("job.dead", raw).should contain("[encrypted]")
      end
    end
  end
end
