require "./support"

# Hardening of the serving portal from the launch audit's follow-ups (#183).
describe "Portal hardening" do
  it "never links a provider's identity to an existing account by email" do
    source = File.read("src/services/control_plane/identity_federation.cr")
    source.should contain("link_by_email: false")
    source.should_not contain("config.link_by_email?")
    # An existing account is refused before anything is linked or inserted for it.
    refusal = source.index(%(raise ApiFailure.new(403, "sso_link_required"))).not_nil!
    refusal.should be < source.index("Records::AuthlyExternalIdentity.insert").not_nil!
  end

  it "stops the trial sweeps when the portal shuts down" do
    serve = File.read("src/cli/control_plane_cli.cr")
    serve.index("maintenance.stop").not_nil!.should be < serve.index("trial_notices.try(&.stop)").not_nil!
  end

  if url = ENV["CONTROL_TEST_DATABASE_URL"]?
    it "cancels a statement of the serving portal that runs too long, and leaves the other commands alone" do
      env = {"DATABASE_URL" => url, "JOOBQUI_ENCRYPTION_KEYS" => "k1:#{Base64.strict_encode(Random::Secure.random_bytes(32))}", "JOOBQUI_METRICS_TOKEN" => "m" * 32}
      serving = ControlPlaneSpec::CP::Configuration.new(env, serving: true).database_url
      URI.parse(serving).query_params["statement_timeout"].should eq("30000")
      URI.parse(ControlPlaneSpec::CP::Configuration.new(env).database_url).query_params.has_key?("statement_timeout").should be_false
      # An operator's own value in the URL is kept.
      own = url + (url.includes?('?') ? "&" : "?") + "statement_timeout=150"
      limited = ControlPlaneSpec::CP::Configuration.new(env.merge({"DATABASE_URL" => own}), serving: true).database_url
      DB.open(limited) do |db|
        db.query_one("SHOW statement_timeout", as: String).should eq("150ms")
        expect_raises(Exception, /statement timeout/) { db.exec("SELECT pg_sleep(2)") }
      end
      DB.open(serving) { |db| db.query_one("SHOW statement_timeout", as: String).should eq("30s") }
    end

    it "sweeps the trial mails until it is stopped" do
      db = DB.open(url)
      begin
        ControlPlaneSpec::CP::Migrations.run(db)
        mailer = JoobQUI::SmtpClient.new("127.0.0.1", 1, "", "", "portal@example.test", "JoobQ", JoobQUI::SmtpClient::Security::None)
        notices = JoobQUI::Licensing::LicenceNotices.new(db, mailer, "https://portal.example", async: false)
        sweeper = JoobQUI::Licensing::TrialNotices.new(db, notices)
        sweeper.start(10.milliseconds)
        sleep 50.milliseconds
        sweeper.stop
        sweeper.stop # a second stop is harmless
      ensure
        db.close
      end
    end
  end
end
