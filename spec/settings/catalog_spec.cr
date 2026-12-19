require "spec"
require "../../src/services/settings/catalog"

private alias Catalog = JoobQUI::Settings::Catalog

# Every environment name the code reads, as `ENV["NAME"]`, `env["NAME"]`, `fetch("NAME"` or a JoobQUI/JoobQ/Redis/SMTP
# string literal (the names read through helpers), outside the catalogue itself.
private def names_read_in_src : Set(String)
  names = Set(String).new
  root = File.expand_path("../../src", __DIR__)
  Dir.glob(File.join(root, "**", "*.cr")).each do |file|
    next if file.ends_with?("services/settings/catalog.cr")
    text = File.read(file)
    text.scan(/(?:ENV|env|@env)(?:\[|\.fetch\(|\.has_key\?\()"([A-Z][A-Z0-9_]+)"/) { |m| names << m[1] }
    text.scan(/"((?:JOOBQUI|JOOBQ|REDIS|SMTP)_[A-Z0-9_]+)"/) { |m| names << m[1] }
  end
  names
end

# The code a `--worker` process runs before it forges its queues: every name it reads is sent to a worker that joined
# by token (flagged `worker`, or a bundle extra), or is listed in `NOT_SENT_TO_WORKERS` with why it is not.
WORKER_PATH = %w[initializers/joobq.cr initializers/redis/config.cr initializers/redis/store.cr initializers/payload_keys.cr
  initializers/boot.cr initializers/secret_check.cr services/api/pro.cr services/schedules.cr services/schedules/*.cr
  services/bootstrap/join.cr]

NOT_SENT_TO_WORKERS = {
  # The process's own: the image or the operator decides them.
  "own" => %w[CRYSTAL_ENV JOOBQ_ENV JOOBQ_CONFIG_FILE JOOBQ_CONFIG_PATH FLY_APP_NAME],
  # How the worker joins: its own environment.
  "join" => %w[JOOBQUI_URL JOOBQUI_JOIN_TOKEN],
  # A path on the web process's host: a worker that joined from elsewhere sets its own.
  "paths" => %w[REDIS_CA_FILE],
  # Secrets of the web process, which a worker does not need.
  "web secrets" => %w[SESSION_SECRET DATABASE_URL],
}

# What a release before 0.9.0 read for its licence, the portal and the Pro key: no setting now.
LICENCE_NAMES = %w[JOOBQUI_ENROLLMENT_TOKEN JOOBQUI_ENROLLMENT_TOKEN_FILE JOOBQUI_PORTAL_URL JOOBQUI_DEPLOYMENT_NAME JOOBQUI_LICENSE_DEV_BYPASS
  JOOBQUI_LICENSE_PUBLIC_KEYS JOOBQUI_LICENSE_PUBLIC_KEYS_FILE JOOBQUI_LICENSE JOOBQUI_LICENSE_FILE JOOBQUI_LICENSE_PATH
  JOOBQUI_SAAS_ISSUER JOOBQUI_SAAS_ORGANIZATION_ID JOOBQUI_SAAS_CLIENT_ID JOOBQUI_SAAS_CLIENT_SECRET
  JOOBQ_PRO_LICENSE JOOBQ_PRO_LICENSE_FILE JOOBQ_PRO_PUBLIC_KEYS JOOBQ_PRO_LICENSE_SIGNING_KEY JOOBQ_PRO_LICENSE_SIGNING_KEY_FILE
  JOOBQ_PRO_LICENSE_SIGNING_KID]

private def names_read_on_the_worker_path : Set(String)
  names = Set(String).new
  root = File.expand_path("../../src", __DIR__)
  WORKER_PATH.flat_map { |pattern| Dir.glob(File.join(root, pattern)).tap { |found| raise "#{pattern} matches no file" if found.empty? } }.each do |file|
    text = File.read(file)
    text.scan(/(?:ENV|env|@env)(?:\[|\.fetch\(|\.has_key\?\()"([A-Z][A-Z0-9_]+)"/) { |m| names << m[1] }
    text.scan(/"((?:JOOBQUI|JOOBQ|REDIS|SMTP)_[A-Z0-9_]+)"/) { |m| names << m[1] }
  end
  names
end

private def entry(name : String) : JoobQUI::Settings::Entry
  Catalog[name]? || raise "#{name} is not catalogued"
end

describe JoobQUI::Settings::Catalog do
  it "is committed for the documentation as joobqui-selfhosted settings:catalog --json prints it" do
    path = File.expand_path("../../#{Catalog::DOCUMENT_PATH}", __DIR__)
    fresh = Catalog.document
    if ENV["UPDATE_SETTINGS_CATALOG"]? == "1"
      File.write(path, fresh)
    end
    unless File.exists?(path) && File.read(path) == fresh
      fail "#{Catalog::DOCUMENT_PATH} is stale: run UPDATE_SETTINGS_CATALOG=1 crystal spec spec/settings/catalog_spec.cr (or joobqui-selfhosted settings:catalog --json > #{Catalog::DOCUMENT_PATH})"
    end
    document = JSON.parse(fresh)
    document["settings"].as_a.map(&.["name"].as_s).should eq(Catalog::ENTRIES.map(&.name))
    document["settings"].as_a.select(&.["worker"].as_bool).map(&.["name"].as_s).should eq(Catalog::ENTRIES.map(&.name) & Catalog.worker_names)
  end

  it "knows every name read in src/: catalogued, or exempt with a reason" do
    missing = names_read_in_src.reject { |name| Catalog[name]? || Catalog.exempt?(name) }
    missing.sort.should eq([] of String)
  end

  it "sends a worker that joined by token every name a worker reads, or says why not" do
    read = names_read_on_the_worker_path
    read.should contain("REDIS_HOST")
    missing = read.reject { |name| Catalog.worker_names.includes?(name) || NOT_SENT_TO_WORKERS.values.flatten.includes?(name) }
    missing.sort.should eq([] of String)
  end

  it "has no licence, portal or Pro key setting: none is catalogued, exempt, read by the code or sent to a worker" do
    LICENCE_NAMES.each do |name|
      Catalog[name]?.should be_nil
      Catalog.exempt?(name).should be_false
    end
    (names_read_in_src & LICENCE_NAMES.to_set).should be_empty
    (Catalog.worker_names & LICENCE_NAMES).should be_empty
    (Catalog::ENTRIES.map(&.name) + Catalog::EXEMPT.values.flatten).select(/LICEN[SC]E|PORTAL|SAAS|ENROLL/).should be_empty
    JSON.parse(Catalog.document).to_json.downcase.should_not match(/licen[sc]e|portal|enterprise/)
  end

  it "never sends a worker the web process's secrets, keys or trust roots" do
    Catalog.worker_names.should contain("REDIS_PASS")
    Catalog.worker_names.should contain("JOOBQUI_PAYLOAD_KEYS")
    Catalog.worker_names.should_not contain("REDIS_CA_FILE") # a file on the web process's host
    (Catalog.worker_names & Catalog::NEVER_TO_WORKERS).should be_empty
    (Catalog.worker_names & %w[SESSION_SECRET JOOBQUI_SECRETS_KEY DATABASE_URL JOOBQUI_BOOTSTRAP_KEY]).should be_empty
    Catalog::ENTRIES.select(&.worker).map(&.name).each { |name| entry(name).store.none?.should be_false }
  end

  it "lists each name once, never both catalogued and exempt" do
    Catalog::ENTRIES.map(&.name).uniq.size.should eq(Catalog::ENTRIES.size)
    Catalog::ENTRIES.select { |e| Catalog.exempt?(e.name) }.map(&.name).should be_empty
    exempt = Catalog::EXEMPT.values.flatten
    exempt.uniq.size.should eq(exempt.size)
  end

  it "keeps what the server needs before PostgreSQL in the bootstrap file, the rest in the database" do
    Catalog.names(JoobQUI::Settings::Storage::File).sort.should eq(%w[DATABASE_URL JOOBQUI_PUBLIC_URL REDIS_CA_FILE REDIS_HOST REDIS_PASS REDIS_PORT REDIS_TLS REDIS_TLS_VERIFY REDIS_URL REDIS_USER])
    # Nothing is shown read-only: what the process decides and the paths on the server's disk are not the console's
    # to manage, so they are not catalogued at all.
    Catalog.names(JoobQUI::Settings::Storage::None).should be_empty
    %w[HOST PORT CRYSTAL_ENV JOOBQ_ENV LOG_LEVEL JOOBQUI_UI_DIR JOOBQUI_WORKFLOW_ARCHIVE_DIR].each do |name|
      Catalog[name]?.should be_nil
      Catalog.exempt?(name).should be_true
    end
    # The sender defaults to this server's own address, never the vendor's.
    entry("SMTP_FROM").default.should be_nil
    # The settings read for every request or message are the only live ones.
    Catalog.live_names.sort.should eq(%w[JOOBQUI_ALLOW_ENV_TOKEN_ADMIN JOOBQUI_CLIENT_IP_HEADER JOOBQUI_SDK_MIN_VERSION JOOBQUI_SDK_TOKEN JOOBQUI_SIEM_TOKEN JOOBQUI_SIEM_URL JOOBQUI_TRUSTED_PROXIES SMTP_FROM SMTP_FROM_NAME SMTP_HOST SMTP_PASSWORD SMTP_PORT SMTP_USERNAME])
    %w[JOOBQUI_SECRETS_KEY SESSION_SECRET JOOBQUI_PAYLOAD_KEYS JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS JOOBQUI_ALLOW_PRIVATE_WEBHOOKS].each { |name| Catalog[name]?.should be_nil }
    %w[DATABASE_URL REDIS_URL REDIS_PASS SMTP_PASSWORD JOOBQUI_OIDC_CLIENT_SECRET JOOBQUI_SDK_TOKEN].each { |name| entry(name).secret?.should be_true }
  end

  it "catalogues the oldest SDK the gateway serves: off by default, live, not secret, beside the SDK token" do
    min = entry("JOOBQUI_SDK_MIN_VERSION")
    {min.group, min.kind, min.store, min.apply, min.default, min.secret?}.should eq({JoobQUI::Settings::Group::Security,
                                                                                     JoobQUI::Settings::Kind::String, JoobQUI::Settings::Storage::Database, JoobQUI::Settings::Apply::Live, nil, false})
    min.help.should contain("426")
  end

  it "normalizes values to one canonical form and names the rule a bad value breaks" do
    Catalog.normalize(entry("REDIS_TLS"), " Yes ").should eq("true")
    Catalog.normalize(entry("SMTP_PORT"), "2525").should eq("2525")
    Catalog.normalize(entry("REDIS_HOST"), "10.0.0.7").should eq("10.0.0.7")
    Catalog.normalize(entry("SMTP_HOST"), "smtp.example.com").should eq("smtp.example.com")
    Catalog.normalize(entry("JOOBQUI_CLIENT_IP_HEADER"), "Fly-Client-IP").should eq("Fly-Client-IP")
    Catalog.normalize(entry("JOOBQUI_SDK_MIN_VERSION"), " 0.7.0 ").should eq("0.7.0")
    # Only the workflow and runtime groups are not critical.
    JoobQUI::Settings::Group.values.reject(&.critical?).should eq([JoobQUI::Settings::Group::Workflows, JoobQUI::Settings::Group::Runtime])
    Catalog.normalize(entry("JOOBQUI_SIGNUP"), "OPEN").should eq("open")
    Catalog.normalize(entry("JOOBQUI_MFA_REQUIRED_ROLES"), "Admin, operator,admin").should eq("admin,operator")
    Catalog.normalize(entry("JOOBQUI_PUBLIC_URL"), "https://q.example:8443/").should eq("https://q.example:8443")
    Catalog.normalize(entry("DATABASE_URL"), "postgresql://u:p@h/db").should eq("postgresql://u:p@h/db")
    {
      {"SMTP_PORT", "0", "must be from 1 to 65535"}, {"SMTP_PORT", "x", "must be a whole number"},
      {"REDIS_TLS", "maybe", "must be true or false"}, {"JOOBQUI_SIGNUP", "sometimes", "must be one of closed, invite, open"},
      {"JOOBQUI_MFA_REQUIRED_ROLES", "root", "items must be among viewer, operator, admin"},
      {"JOOBQUI_PUBLIC_URL", "http://q.example", "must be a https:// address"},
      {"JOOBQUI_PUBLIC_URL", "https://q.example/console", "must be only the scheme and host (and port), without a path"},
      {"DATABASE_URL", "mysql://u:secret-pw@h/db", "must be a postgres:// or postgresql:// address"},
      {"SMTP_HOST", "a\nb", "must be one line, without control characters"},
      {"SMTP_HOST", "mail.example.com/x", "must be a host name or an IP address"}, {"REDIS_HOST", "-bad", "must be a host name or an IP address"},
      {"JOOBQUI_CLIENT_IP_HEADER", "X Real IP", "must be an HTTP header name (letters, digits and - only)"},
      {"JOOBQUI_SDK_MIN_VERSION", "0.7", "must be a version X.Y.Z (numbers only)"}, {"JOOBQUI_SDK_MIN_VERSION", "v0.7.0", "must be a version X.Y.Z (numbers only)"},
      {"JOOBQUI_AUDIT_RETENTION_DAYS", "29", "must be from 30 to 36500"}, {"SMTP_HOST", "  ", "must not be empty (clear it to use the default)"},
    }.each do |name, value, message|
      error = expect_raises(JoobQUI::Settings::Invalid) { Catalog.normalize(entry(name), value) }
      error.message.should eq(message)
      error.message.to_s.should_not contain("secret-pw")
    end
  end

  describe "audit streaming (the SIEM destination)" do
    it "has its own critical group, Audit streaming" do
      group = JoobQUI::Settings::Group.parse?("Audit")
      group.should_not be_nil
      group = group.not_nil!
      {group.wire, group.label, group.critical?}.should eq({"audit", "Audit streaming", true})
    end

    it "catalogues the destination URL (https only) and its write-only token, live, in the database, each with help" do
      url = Catalog["JOOBQUI_SIEM_URL"]?
      token = Catalog["JOOBQUI_SIEM_TOKEN"]?
      url.should_not be_nil
      token.should_not be_nil
      url = url.not_nil!
      token = token.not_nil!
      {url.group.wire, url.kind, url.store, url.apply}.should eq({"audit", JoobQUI::Settings::Kind::Url, JoobQUI::Settings::Storage::Database, JoobQUI::Settings::Apply::Live})
      {token.group.wire, token.kind, token.store, token.apply}.should eq({"audit", JoobQUI::Settings::Kind::Secret, JoobQUI::Settings::Storage::Database, JoobQUI::Settings::Apply::Live})
      url.secret?.should be_false
      token.secret?.should be_true # a secret is sealed and never returned by the settings API
      url.help.strip.should_not be_empty
      token.help.strip.should_not be_empty
      Catalog.normalize(url, " https://siem.example:8088/services/collector ").should eq("https://siem.example:8088/services/collector")
      %w[http://siem.example/hec ftp://siem.example/hec file:///etc/passwd].each do |value|
        error = expect_raises(JoobQUI::Settings::Invalid) { Catalog.normalize(url, value) }
        error.message.should eq("must be a https:// address")
      end
    end

    it "lists both settings in the documentation document, the token marked secret" do
      document = JSON.parse(Catalog.document)
      document["groups"].as_a.map(&.["id"].as_s).should contain("audit")
      document["groups"].as_a.find { |group| group["id"].as_s == "audit" }.try(&.["label"].as_s).should eq("Audit streaming")
      settings = document["settings"].as_a
      url = settings.find { |setting| setting["name"].as_s == "JOOBQUI_SIEM_URL" }
      token = settings.find { |setting| setting["name"].as_s == "JOOBQUI_SIEM_TOKEN" }
      url.should_not be_nil
      token.should_not be_nil
      {url.not_nil!["group"].as_s, url.not_nil!["secret"].as_bool}.should eq({"audit", false})
      {token.not_nil!["group"].as_s, token.not_nil!["secret"].as_bool}.should eq({"audit", true})
    end
  end
end
