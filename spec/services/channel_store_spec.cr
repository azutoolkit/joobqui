require "../../src/joobqui"
require "../api/support"

private alias Notify = JoobQUI::Api::Notifications

private def sealed_columns(id : Int64) : {String?, String?}
  JOOBQ_DB.exec_query do |db|
    db.query_one("SELECT url_sealed, secret_sealed FROM notification_channels WHERE id = $1", id, as: {String?, String?})
  end
end

private def named(tag : String = Random.rand(1_000_000).to_s) : Notify::Destination
  Notify::Destination.new("spec-#{tag}", Notify::Kind::Pagerduty, true, JoobQPro::Alerting::AlertSeverity::Error, nil,
    "https://events.pagerduty.com/v2/enqueue", "routing-key-#{tag}")
end

describe JoobQUI::Api::Notifications::SecretBox do
  it "seals a value so that only the same key opens it, and never seals the same value the same way twice" do
    box = Notify::SecretBox.new("key one")
    sealed = box.seal("https://hooks.slack.com/services/T/B/token")

    sealed.should_not contain("slack")
    box.seal("https://hooks.slack.com/services/T/B/token").should_not eq(sealed)
    box.open(sealed).should eq("https://hooks.slack.com/services/T/B/token")
    box.open(box.seal("")).should eq("")
    box.open(box.seal("ünïcode ✓")).should eq("ünïcode ✓")
    expect_raises(Notify::SecretBox::Unreadable) { Notify::SecretBox.new("key two").open(sealed) }
  end

  it "notices tampering and junk" do
    box = Notify::SecretBox.new("key one")
    raw = Base64.decode(box.seal("secret"))
    raw[raw.size - 1] ^= 1
    expect_raises(Notify::SecretBox::Unreadable) { box.open(Base64.strict_encode(raw)) }
    expect_raises(Notify::SecretBox::Unreadable) { box.open("not base64 !!") }
    expect_raises(Notify::SecretBox::Unreadable) { box.open("") }
  end

  it "will not make a key from nothing" do
    expect_raises(ArgumentError, /JOOBQUI_SECRETS_KEY/) { Notify::SecretBox.new("") }
  end
end

describe JoobQUI::PgChannelStore do
  box = Notify::SecretBox.new("spec key")
  store = JoobQUI::PgChannelStore.new(box)
  created = [] of Int64

  before_each { JoobQUI.migrate! }

  after_each do
    created.each { |id| store.delete(id) }
    created.clear
  end

  it "keeps a channel and gives back what was put in" do
    saved = store.create(named("a"))
    created << saved.id.not_nil!

    found = store.find(saved.id.not_nil!).not_nil!
    found.name.should eq("spec-a")
    found.kind.should eq(Notify::Kind::Pagerduty)
    found.min_severity.should eq(JoobQPro::Alerting::AlertSeverity::Error)
    found.enabled?.should be_true
    found.url.should eq("https://events.pagerduty.com/v2/enqueue")
    found.secret.should eq("routing-key-a")
    store.all.map(&.name).should contain("spec-a")
  end

  it "stores the URL and key sealed, not in the clear" do
    saved = store.create(named("b"))
    created << saved.id.not_nil!

    url, secret = sealed_columns(saved.id.not_nil!)
    url.to_s.should_not contain("pagerduty")
    secret.to_s.should_not contain("routing-key-b")
    box.open(secret.not_nil!).should eq("routing-key-b")
  end

  it "stores an email channel with no URL or key" do
    mail = Notify::Destination.new("spec-mail-#{Random.rand(1_000_000)}", Notify::Kind::Email, email: "oncall@example.com")
    saved = store.create(mail)
    created << saved.id.not_nil!

    sealed_columns(saved.id.not_nil!).should eq({nil, nil})
    found = store.find(saved.id.not_nil!).not_nil!
    {found.email, found.url, found.secret}.should eq({"oncall@example.com", nil, nil})
  end

  it "updates, and refuses a second channel of the same name in any case" do
    saved = store.create(named("c"))
    created << saved.id.not_nil!

    saved.name = "spec-c-renamed"
    saved.enabled = false
    saved.secret = "rotated"
    store.update(saved)
    found = store.find(saved.id.not_nil!).not_nil!
    {found.name, found.enabled?, found.secret}.should eq({"spec-c-renamed", false, "rotated"})

    expect_raises(JoobQUI::Api::Conflict) { store.create(named("c").tap { |d| d.name = "SPEC-C-RENAMED" }) }
    other = store.create(named("d"))
    created << other.id.not_nil!
    other.name = "spec-c-renamed"
    expect_raises(JoobQUI::Api::Conflict) { store.update(other) }
  end

  it "deletes, and says when there was nothing to delete" do
    saved = store.create(named("e"))
    store.delete(saved.id.not_nil!).should be_true
    store.find(saved.id.not_nil!).should be_nil
    store.delete(saved.id.not_nil!).should be_false
  end

  it "reads a channel whose sealed values cannot be opened as having none, instead of failing the list" do
    saved = store.create(named("f"))
    created << saved.id.not_nil!

    other = JoobQUI::PgChannelStore.new(Notify::SecretBox.new("a different key"))
    found = other.find(saved.id.not_nil!).not_nil!
    {found.url, found.secret}.should eq({nil, nil})
    other.all.map(&.name).should contain("spec-f")
  end

  it "has a table made by the migration or the schema, with a unique lower-case name" do
    JOOBQ_DB.exec_query do |db|
      db.scalar("SELECT COUNT(*) FROM pg_indexes WHERE tablename = 'notification_channels' AND indexname = 'index_notification_channels_on_lower_name'").as(Int64)
    end.should eq(1)
  end
end
