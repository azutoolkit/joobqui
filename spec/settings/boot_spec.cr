require "spec"
require "../../src/joobqui"

private def saved(values : Hash(String, String)) : Hash(String, JoobQUI::Settings::Saved)
  values.transform_values { |value| JoobQUI::Settings::Saved.new(value, Time.utc, "spec") }
end

describe JoobQUI::Settings::Boot do
  it "fills only what the environment and the bootstrap file left unset, and remembers what the process started with" do
    env = {"JOOBQUI_SIGNUP" => "closed", "REDIS_HOST" => "from-file"}
    filled = JoobQUI::Settings::Boot.apply(saved({"JOOBQUI_SIGNUP" => "open", "SMTP_HOST" => "mail.example", "REDIS_HOST" => "from-db", "SESSION_SECRET" => "x"}), env)
    filled.should eq(["SMTP_HOST"])
    env.should eq({"JOOBQUI_SIGNUP" => "closed", "REDIS_HOST" => "from-file", "SMTP_HOST" => "mail.example"})
    started = JoobQUI::Settings::Boot.started
    {started["JOOBQUI_SIGNUP"], started["SMTP_HOST"], started["SMTP_PORT"]}.should eq({"closed", "mail.example", nil})
    started.has_key?("SESSION_SECRET").should be_false
  end

  it "remembers the names the operator's environment sets, before anything fills the rest" do
    JoobQUI::Bootstrap.remember_environment({"DATABASE_URL" => "postgres://x", "EMPTY" => " ", "JOOBQUI_ENROLLMENT_TOKEN" => "once"})
    JoobQUI::Bootstrap.operator_environment.should eq(Set{"DATABASE_URL", "JOOBQUI_ENROLLMENT_TOKEN"})
    # A restart from the console starts from this environment again, without the one-time enrollment token.
    JoobQUI::Bootstrap.original_environment.should eq({"DATABASE_URL" => "postgres://x", "EMPTY" => " "})
  ensure
    JoobQUI::Bootstrap.remember_environment({} of String => String)
  end

  it "opens sealed values with the key, and leaves out (and names) the ones it no longer opens" do
    box = JoobQUI::Settings::BoxSealer.new(JoobQUI::Api::Notifications::SecretBox.new("boot-spec-key"))
    other = JoobQUI::Settings::BoxSealer.new(JoobQUI::Api::Notifications::SecretBox.new("another-key"))
    store = JoobQUI::Settings::MemoryStore.new
    store.write(box, "SMTP_PASSWORD", "pw-1", "spec")
    store.write(other, "JOOBQUI_SDK_TOKEN", "tok-2", "spec")
    store.write(box, "SMTP_HOST", "mail.example", "spec")
    store.put("NOT_A_SETTING", "x", "spec")
    store.put("REDIS_HOST", "file-only", "spec")
    unreadable = [] of String
    opened = JoobQUI::Settings::Store.open(store.rows, box, unreadable)
    opened.transform_values(&.value).should eq({"SMTP_PASSWORD" => "pw-1", "SMTP_HOST" => "mail.example"})
    unreadable.should eq(["JOOBQUI_SDK_TOKEN"])
    JoobQUI::Settings::Store.open(store.rows, JoobQUI::Settings::NoSealer.new).has_key?("SMTP_PASSWORD").should be_false
  end

  describe "in PostgreSQL" do
    it "reads nothing before the first migration, then what the console saved" do
      url = ENV["DATABASE_URL"]?.presence
      pending!("DATABASE_URL not set") unless url
      name = "settings_boot_#{Random::Secure.hex(6)}"
      JOOBQ_DB.exec("CREATE DATABASE #{name}")
      begin
        uri = URI.parse(url)
        uri.path = "/#{name}"
        fresh = uri.to_s
        JoobQUI::Settings::Boot.rows(fresh, 1.second).should be_nil
        DB.open(fresh) do |db|
          db.using_connection { |connection| JoobQUI::Migrations.run(connection) }
          db.exec("INSERT INTO settings (name, value, updated_at, updated_by) VALUES ('JOOBQUI_SIGNUP', 'invite', now(), 'spec')")
        end
        rows = JoobQUI::Settings::Boot.rows(fresh, 1.second).not_nil!
        rows.map { |row| {row.name, row.value, row.updated_by} }.should eq([{"JOOBQUI_SIGNUP", "invite", "spec"}])
      ensure
        JOOBQ_DB.exec("DROP DATABASE IF EXISTS #{name} WITH (FORCE)")
      end
    end

    it "keeps the console's values in the settings table, a secret sealed" do
      pending!("DATABASE_URL not set") unless ENV["DATABASE_URL"]?.presence
      JoobQUI.migrate!
      JOOBQ_DB.exec("DELETE FROM settings")
      box = JoobQUI::Settings::BoxSealer.new(JoobQUI::Api::Notifications::SecretBox.new("pg-spec-key"))
      store = JoobQUI::Settings::PgStore.new
      store.write(box, "SMTP_PASSWORD", "pg-secret-pw", "ada@example.com")
      store.write(box, "JOOBQUI_SIGNUP", "open", "ada@example.com")
      store.write(box, "JOOBQUI_SIGNUP", "invite", "bob@example.com")
      JOOBQ_DB.with_connection { |db| db.query_one("SELECT value FROM settings WHERE name='SMTP_PASSWORD'", as: String) }.should_not contain("pg-secret-pw")
      read = store.read(box)
      {read["SMTP_PASSWORD"].value, read["JOOBQUI_SIGNUP"].value, read["JOOBQUI_SIGNUP"].updated_by}.should eq({"pg-secret-pw", "invite", "bob@example.com"})
      store.write(box, "JOOBQUI_SIGNUP", nil, "ada@example.com")
      store.read(box).has_key?("JOOBQUI_SIGNUP").should be_false
      JOOBQ_DB.exec("DELETE FROM settings")
    end
  end
end
