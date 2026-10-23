require "../../src/joobqui"
require "../api/support"

KEY_A = "a1:#{"00112233445566778899aabbccddeeff" * 2}"
KEY_B = "b2:#{Base64.strict_encode(Bytes.new(32) { |i| (i + 1).to_u8 })}"

private def with_keys(text : String?, &)
  JoobQUI::Crypto::Fields.use(text)
  yield
ensure
  JoobQUI::Crypto::Fields.use(nil)
end

# `jobs/sealed_email_job.cr` seals `email` and `note`, and leaves `template` as it is.
describe JoobQUI::Crypto::Fields do
  it "writes sealed properties of a real job class and reads them back" do
    with_keys(KEY_A) do
      job = SealedEmailJob.new("ada@example.com", "welcome", "call her at 555-0100")
      json = job.to_json

      json.should_not contain("ada@example.com")
      json.should_not contain("555-0100")
      json.should contain("\"template\":\"welcome\"")
      stored = JSON.parse(json)
      stored["email"].as_s.should start_with("jqe1:a1:")

      again = SealedEmailJob.from_json(json)
      again.email.should eq("ada@example.com")
      again.note.should eq("call her at 555-0100")
      again.template.should eq("welcome")
    end
  end

  it "keeps the plain text out of Redis when the job is enqueued" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    with_keys(KEY_A) do
      ApiSpec.store.enqueue(SealedEmailJob.new("grace@example.com", "welcome", "top secret note"))

      raw = ApiSpec.store.redis.lrange("email", 0, -1).map(&.to_s)
      raw.size.should eq(1)
      raw.first.should_not contain("grace@example.com")
      raw.first.should_not contain("top secret note")
      SealedEmailJob.from_json(raw.first).email.should eq("grace@example.com")
    end
  end

  it "uses a new nonce every time, so equal values do not look equal" do
    with_keys(KEY_A) do
      first = JoobQUI::Crypto::Fields.seal("same", "SealedEmailJob", "email")
      second = JoobQUI::Crypto::Fields.seal("same", "SealedEmailJob", "email")
      first.should_not eq(second)
      JoobQUI::Crypto::Fields.open(first, "SealedEmailJob", "email").should eq("same")
      JoobQUI::Crypto::Fields.open(second, "SealedEmailJob", "email").should eq("same")
    end
  end

  it "seals the empty string and text with unicode and quotes" do
    with_keys(KEY_A) do
      ["", "héllo \"wörld\" \u{1F600}\n\t\\", "x" * 10_000].each do |text|
        sealed = JoobQUI::Crypto::Fields.seal(text, "J", "f")
        JoobQUI::Crypto::Fields.open(sealed, "J", "f").should eq(text)
      end
    end
  end

  it "refuses a value moved to another field or class" do
    with_keys(KEY_A) do
      sealed = JoobQUI::Crypto::Fields.seal("secret", "SealedEmailJob", "email")
      expect_raises(JoobQUI::Crypto::Fields::Error, /could not be opened/) { JoobQUI::Crypto::Fields.open(sealed, "SealedEmailJob", "note") }
      expect_raises(JoobQUI::Crypto::Fields::Error, /could not be opened/) { JoobQUI::Crypto::Fields.open(sealed, "OtherJob", "email") }

      json = JSON.parse(SealedEmailJob.new("a@b.c", "welcome", "n").to_json).as_h
      json["note"] = json["email"] # the sealed email pasted into the note
      expect_raises(JoobQUI::Crypto::Fields::Error) { SealedEmailJob.from_json(json.to_json) }
    end
  end

  it "refuses a value that was altered, cut short or is not sealed" do
    with_keys(KEY_A) do
      sealed = JoobQUI::Crypto::Fields.seal("secret", "J", "f")
      body = sealed.rpartition(':')
      raw = Base64.decode(body[2].tr("-_", "+/"))
      [0, 5, raw.size - 1].each do |at| # the nonce, the ciphertext, the tag
        flipped = raw.dup
        flipped[at] = flipped[at] ^ 0x01
        bad = "#{body[0]}:#{Base64.urlsafe_encode(flipped, padding: false)}"
        expect_raises(JoobQUI::Crypto::Fields::Error, /could not be opened/) { JoobQUI::Crypto::Fields.open(bad, "J", "f") }
      end
      expect_raises(JoobQUI::Crypto::Fields::Error, /damaged/) { JoobQUI::Crypto::Fields.open("#{body[0]}:AAAA", "J", "f") }
      expect_raises(JoobQUI::Crypto::Fields::Error, /damaged/) { JoobQUI::Crypto::Fields.open("#{body[0]}:!!!!", "J", "f") }
      expect_raises(JoobQUI::Crypto::Fields::Error, /not a sealed value/) { JoobQUI::Crypto::Fields.open("plain text", "J", "f") }
      expect_raises(JoobQUI::Crypto::Fields::Error, /not configured/) { JoobQUI::Crypto::Fields.open("jqe1:zz", "J", "f") }
    end
  end

  it "refuses a job whose sealed property is plain text, unless plain values are allowed while draining old jobs" do
    with_keys(KEY_A) do
      stored = JSON.parse(SealedEmailJob.new("x@y.z").to_json).as_h
      stored["email"] = JSON::Any.new("old@example.com") # a job written before sealing was adopted
      plain = stored.to_json
      expect_raises(JoobQUI::Crypto::Fields::Error, /not a sealed value/) { SealedEmailJob.from_json(plain) }

      lenient = JoobQUI::Crypto::Fields::Sealed.new("SealedEmailJob", "email", :allow)
      lenient.from_json(JSON::PullParser.new(%("old@example.com"))).should eq("old@example.com")
      sealed = JoobQUI::Crypto::Fields.seal("new@example.com", "SealedEmailJob", "email")
      lenient.from_json(JSON::PullParser.new(sealed.to_json)).should eq("new@example.com")
    end
  end

  describe "keys" do
    it "seals with the first key and opens with any, so a key can be rotated in and later retired" do
      old = with_keys(KEY_A) { JoobQUI::Crypto::Fields.seal("v1", "J", "f") }
      with_keys("#{KEY_B},#{KEY_A}") do
        JoobQUI::Crypto::Fields.open(old, "J", "f").should eq("v1")
        fresh = JoobQUI::Crypto::Fields.seal("v2", "J", "f")
        fresh.should start_with("jqe1:b2:")
        JoobQUI::Crypto::Fields.open(fresh, "J", "f").should eq("v2")
      end
      # the old key is retired: what it sealed can no longer be opened
      with_keys(KEY_B) do
        expect_raises(JoobQUI::Crypto::Fields::Error, /sealed with key "a1", which is not configured/) { JoobQUI::Crypto::Fields.open(old, "J", "f") }
      end
    end

    it "is refused without a key, so a missing variable never writes plain text" do
      with_keys(nil) do
        ENV.delete("JOOBQUI_PAYLOAD_KEY")
        expect_raises(JoobQUI::Crypto::Fields::Error, /JOOBQUI_PAYLOAD_KEY is not set/) { SealedEmailJob.new("a@b.c").to_json }
      end
    end

    it "accepts 32 bytes as hex or base64 and nothing else, without printing the key in the message" do
      JoobQUI::Crypto::Fields::Keys.parse(KEY_A).current_id.should eq("a1")
      JoobQUI::Crypto::Fields::Keys.parse(KEY_B).current_id.should eq("b2")
      JoobQUI::Crypto::Fields::Keys.parse(" a1:#{"ab" * 32} , b-2:#{Base64.urlsafe_encode(Bytes.new(32, 7_u8))}").ids.should eq(%w[a1 b-2])

      short = "k:#{Base64.strict_encode(Bytes.new(16, 1_u8))}"
      error = expect_raises(JoobQUI::Crypto::Fields::Error, /must be 32 bytes \(it is 16\)/) { JoobQUI::Crypto::Fields::Keys.parse(short) }
      error.message.to_s.should_not contain(short.partition(':')[2])
      ["", "   ", ",", "nokeyid", ":#{"ab" * 32}", "UPPER:#{"ab" * 32}", "a:%%%", "a1:#{"ab" * 32},a1:#{"cd" * 32}", "#{"x" * 17}:#{"ab" * 32}"].each do |bad|
        expect_raises(JoobQUI::Crypto::Fields::Error) { JoobQUI::Crypto::Fields::Keys.parse(bad) }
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

        secret_named = JoobQUI::Api::JobPayload.redact(JSON.parse(%({"password":"#{JoobQUI::Crypto::Fields.seal("p", "J", "password")}"})))
        secret_named["password"].as_s.should eq("[encrypted]")
      end
    end

    it "hides a sealed value inside nested data and error texts, without a key being configured" do
      sealed = with_keys(KEY_A) { JoobQUI::Crypto::Fields.seal("x", "J", "f") }
      with_keys(nil) do
        ENV.delete("JOOBQUI_PAYLOAD_KEY")
        nested = JoobQUI::Api::JobPayload.redact(JSON.parse(%({"args":[{"v":"#{sealed}"},"#{sealed}"],"error":{"message":"bad input #{sealed} at step 2"}})))
        nested.to_json.should_not contain("jqe1")
        nested["args"][0]["v"].as_s.should eq("[encrypted]")
        nested["error"]["message"].as_s.should eq("bad input [encrypted] at step 2")
        JoobQUI::Api::JobPayload.redact_text("quoted #{sealed}.").should eq("quoted [encrypted].")
      end
    end

    it "leaves ordinary text that merely starts like a sealed value alone" do
      JoobQUI::Api::JobPayload.redact_text("see jqe1: docs").should eq("see jqe1: docs")
      JoobQUI::Api::JobPayload.redact(JSON.parse(%({"note":"jqe1 is a prefix"})))["note"].as_s.should eq("jqe1 is a prefix")
    end
  end
end
