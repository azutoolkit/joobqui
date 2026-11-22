require "./support"

private def pro_signing_pem : String
  io = IO::Memory.new
  io.write(JoobQUI::Licensing::Ed25519::PKCS8_PREFIX)
  io.write(Random::Secure.random_bytes(32))
  "-----BEGIN PRIVATE KEY-----\n#{Base64.strict_encode(io.to_slice)}\n-----END PRIVATE KEY-----\n"
end

describe JoobQUI::Licensing::LaunchChecks do
  checks = JoobQUI::Licensing::LaunchChecks
  ready = {
    "JOOBQUI_STRIPE_SECRET_KEY"     => "sk_live_" + "a" * 24,
    "JOOBQ_PRO_LICENSE_SIGNING_KEY" => pro_signing_pem,
    "SMTP_HOST"                     => "smtp.postmarkapp.com",
    "SMTP_FROM"                     => "support@joobq.io",
    "JOOBQUI_MAIL_POSTAL_ADDRESS"   => "1 Main Street, Newark, NJ 07102, United States",
  }

  it "asks for nothing without Stripe or on a test key" do
    checks.refusals(Hash(String, String).new).should be_empty
    checks.refusals({"JOOBQUI_STRIPE_SECRET_KEY" => "sk_test_" + "a" * 24}).should be_empty
    checks.refusals({"JOOBQUI_STRIPE_SECRET_KEY" => "rk_test_" + "a" * 24}).should be_empty
  end

  it "lets a portal with a live key start once the Pro key, the sender and the postal address are set" do
    checks.refusals(ready).should be_empty
    checks.refusals(ready.merge({"JOOBQUI_STRIPE_SECRET_KEY" => "rk_live_" + "a" * 24})).should be_empty
  end

  it "refuses a live key without a usable Pro signing key: paid customers would get no Pro key" do
    checks.refusals(ready.reject("JOOBQ_PRO_LICENSE_SIGNING_KEY")).join.should contain("JOOBQ_PRO_LICENSE_SIGNING_KEY")
    checks.refusals(ready.merge({"JOOBQ_PRO_LICENSE_SIGNING_KEY" => "not a key"})).join.should contain("invalid_pro_signing_key")
    missing = ready.reject("JOOBQ_PRO_LICENSE_SIGNING_KEY").merge({"JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE" => "/nonexistent/pro.pem"})
    checks.refusals(missing).join.should contain("unreadable_pro_signing_key")
  end

  it "refuses a live key without mail, a sender or a postal address, and names each one" do
    checks.refusals(ready.reject("SMTP_HOST")).join.should contain("SMTP_HOST")
    checks.refusals(ready.merge({"SMTP_FROM" => " "})).join.should contain("SMTP_FROM")
    checks.refusals(ready.reject("JOOBQUI_MAIL_POSTAL_ADDRESS")).join.should contain("JOOBQUI_MAIL_POSTAL_ADDRESS")
    all = checks.refusals({"JOOBQUI_STRIPE_SECRET_KEY" => ready["JOOBQUI_STRIPE_SECRET_KEY"]})
    all.size.should eq(3)
    all.join.should_not contain("sk_live_") # names, never values
  end

  it "reads the live key from its file too" do
    file = File.tempfile("stripe") { |io| io.print("sk_live_" + "b" * 24) }
    checks.live_billing?({"JOOBQUI_STRIPE_SECRET_KEY_FILE" => file.path}).should be_true
    checks.refusals({"JOOBQUI_STRIPE_SECRET_KEY_FILE" => file.path}).size.should eq(3)
  ensure
    file.try(&.delete)
  end

  it "never sends portal mail from a placeholder address" do
    JoobQUI::ControlPlane::RecoveryMail::SUPPORT.should eq("support@joobq.io")
    Dir.glob("src/**/*.cr").each { |path| File.read(path).should_not contain("joobqui.example") }
  end
end
