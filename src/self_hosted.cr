require "json"
require "./version"

# A lightweight diagnostic path before legacy configuration/engine initialization.
if ARGV == ["version"]
  puts({
    joobqui:        JoobQUI::VERSION,
    crystal:        Crystal::VERSION,
    mode:           "self-hosted",
    authentication: "local",
  }.to_json)
  exit 0
end

# `joobqui-selfhosted settings:catalog --json`: the settings the console offers, as the configuration reference reads them
# (docs/reference-data/settings.json is this output). Nothing is loaded or connected.
require "./services/settings/catalog"
if ARGV == ["settings:catalog", "--json"]
  print JoobQUI::Settings::Catalog.document
  exit 0
end

# The self-hosted configuration supports Docker secret files (*_FILE).
require "./initializers/secret_files"
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SDK_TOKEN JOOBQUI_JOIN_TOKEN]).try { |problem| abort problem }
# What the operator set, before anything below fills the rest in: the console's Settings page shows these as locked.
require "./services/bootstrap"
JoobQUI::Bootstrap.remember_environment(ENV)
# Variables an earlier version read for its licence do nothing now: say so once, so an upgrade is not puzzling. Only
# what the operator set counts (asked before the bootstrap file fills the environment).
%w[JOOBQUI_ENROLLMENT_TOKEN JOOBQUI_ENROLLMENT_TOKEN_FILE JOOBQUI_PORTAL_URL JOOBQUI_DEPLOYMENT_NAME JOOBQUI_LICENSE_DEV_BYPASS
  JOOBQUI_LICENSE_PUBLIC_KEYS JOOBQUI_LICENSE_PUBLIC_KEYS_FILE JOOBQ_PRO_PUBLIC_KEYS JOOBQ_PRO_LICENSE JOOBQ_PRO_LICENSE_FILE
  JOOBQUI_LICENSE JOOBQUI_LICENSE_FILE JOOBQUI_LICENSE_PATH JOOBQUI_SAAS_ISSUER JOOBQUI_SAAS_ORGANIZATION_ID
  JOOBQUI_SAAS_CLIENT_ID JOOBQUI_SAAS_CLIENT_SECRET JOOBQUI_SAAS_CLIENT_SECRET_FILE].each do |name|
  STDERR.puts "WARNING: #{name} is set but no longer read: JoobQUI needs no licence. Remove it." if JoobQUI::Bootstrap.set?(ENV, name)
end

# A `--worker` started elsewhere with only JOOBQUI_URL and a join token (Settings → Workers) fetches its configuration
# from the web process before anything reads it, and follows it (see `Bootstrap::Join`): the operator's environment wins,
# and the bootstrap file and the settings saved in PostgreSQL are not read (it needs neither the data volume nor the
# database). The token leaves the environment here; a restart gets it from the remembered environment.
require "./services/bootstrap/join"
joined = false
if JoobQUI::Bootstrap::Join.requested?(ARGV)
  begin
    join = JoobQUI::Bootstrap::Join.from_env(ENV)
    filled = join.start(ENV)
    joined = true
    STDOUT.puts "Joined #{join.origin} with a join token (#{filled.size} settings from the server); following its changes."
  rescue ex : JoobQUI::Bootstrap::Join::Revoked
    abort "ERROR: join token revoked or not valid: #{ex.message}. Make a new one in Settings → Workers."
  rescue ex : JoobQUI::Bootstrap::Join::Invalid | JoobQUI::Bootstrap::Join::Unavailable
    abort "ERROR: this worker cannot join the server: #{ex.message}"
  end
end
ENV.delete(JoobQUI::Bootstrap::Join::TOKEN_ENV)

# What the setup wizard saved on the data volume (the connections, the public URL, the generated secrets) fills
# every setting the environment leaves unset. Without it, and without DATABASE_URL or a Redis address, the web process
# runs the setup wizard instead of the server and restarts itself into the server when the wizard is finished.
require "./services/bootstrap/setup_server"
bootstrap_store = JoobQUI::Bootstrap::Store.default
bootstrap_document = begin
  joined ? nil : bootstrap_store.load
rescue ex : JoobQUI::Bootstrap::Invalid
  abort "ERROR: #{ex.message}"
end
bootstrap_document.try { |document| JoobQUI::Bootstrap.apply(document) }
if JoobQUI::Bootstrap.setup_required?(bootstrap_document, ARGV)
  JoobQUI::Bootstrap::SetupServer.new(bootstrap_store).run
  exit 0
end
# A server whose connections are in the environment (so the page is not shown) and that has no SESSION_SECRET, in the
# environment or in its bootstrap file: generate the secrets now, as the page would, and keep them on the data volume.
if ARGV.empty? && !joined
  begin
    made = JoobQUI::Bootstrap.complete_secrets(bootstrap_store)
    unless made.empty?
      STDOUT.puts "Generated #{made.join(", ")}; saved in #{bootstrap_store.path}. Keep that volume (and back it up with " \
                  "the database): every instance must use the same secrets, so give other instances the same volume or " \
                  "set SESSION_SECRET for all of them."
    end
  rescue ex : JoobQUI::Bootstrap::Invalid
    abort "ERROR: SESSION_SECRET is not set and could not be generated: #{ex.message}. Or set SESSION_SECRET yourself (openssl rand -hex 32)."
  end
end
# The file's key is read; nothing this process starts needs it in its environment. The Settings page writes the file
# again (connections, the public address), so it keeps its own copy of the key.
JoobQUI::Settings::Boot.bootstrap_store = JoobQUI::Bootstrap::Store.new(bootstrap_store.dir,
  ENV[JoobQUI::Bootstrap::Store::KEY_ENV]?.try { |key| {JoobQUI::Bootstrap::Store::KEY_ENV => key} } || {} of String => String)
ENV.delete(JoobQUI::Bootstrap::Store::KEY_ENV)

if ARGV.first?.try(&.starts_with?("sdk:")) || ARGV.includes?("--demo-worker")
  ENV["SESSION_SECRET"] ||= "sdk-cli-ephemeral-session-secret-0123456789abcdef"
end

# The settings saved in the console (PostgreSQL) fill what the environment and the bootstrap file leave unset, before
# anything reads them. Before the first migration there is no table yet, and nothing to read.
require "./services/settings/boot"
if JoobQUI.database_configured? && !joined
  begin
    if rows = JoobQUI::Settings::Boot.rows(ENV["DATABASE_URL"].strip, JoobQUI::Boot.wait)
      sealer = (JoobQUI::Settings::BoxSealer.new rescue JoobQUI::Settings::NoSealer.new)
      unreadable = [] of String
      saved = JoobQUI::Settings::Store.open(rows, sealer, unreadable)
      STDERR.puts "WARNING: these saved settings cannot be opened with the current JOOBQUI_SECRETS_KEY and are ignored: #{unreadable.join(", ")}" unless unreadable.empty?
      JoobQUI::Settings::Boot.apply(saved)
    else
      JoobQUI::Settings::Boot.remember
    end
  rescue ex : DB::Error | IO::Error | Socket::Error
    abort "ERROR: the settings saved in the console could not be read from PostgreSQL (#{ex.class.name}). Is PostgreSQL (DATABASE_URL) reachable?"
  end
else
  JoobQUI::Settings::Boot.remember
end

require "./app"
