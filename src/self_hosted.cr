require "json"
require "./version"
require "./services/licensing/trusted_keys"

# A lightweight diagnostic path before legacy configuration/engine initialization.
if ARGV == ["version"]
  puts({
    joobqui:        JoobQUI::VERSION,
    crystal:        Crystal::VERSION,
    mode:           "self-hosted",
    authentication: "local",
    licensing:      "smart_token",
    # "compiled": licences verify only against keys compiled in (`Licensing::TrustedKeys::OVERRIDE_ALLOWED` is false)
    # and there is at least one. "none": a release build with no key compiled in, which can verify no licence at all;
    # the release image build asserts "compiled", so such an image cannot be built.
    license_keys: JoobQUI::Licensing::TrustedKeys::OVERRIDE_ALLOWED ? "overridable" : (JoobQUI::Licensing::TrustedKeys::BAKED.empty? ? "none" : "compiled"),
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
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SDK_TOKEN JOOBQUI_ENROLLMENT_TOKEN JOOBQUI_JOIN_TOKEN]).try { |problem| abort problem }
# What the operator set, before anything below fills the rest in: the console's Settings page shows these as locked.
require "./services/bootstrap"
JoobQUI::Bootstrap.remember_environment(ENV)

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
# every setting the environment leaves unset. Without it, and without DATABASE_URL, the web process runs the setup
# wizard instead of the server and restarts itself into the server when the wizard is finished.
require "./services/bootstrap/joobq_connect"
require "./services/bootstrap/enrollment"
bootstrap_store = JoobQUI::Bootstrap::Store.default
bootstrap_document = begin
  joined ? nil : bootstrap_store.load
rescue ex : JoobQUI::Bootstrap::Invalid
  abort "ERROR: #{ex.message}"
end
# Every check-in names this installation by the id saved with it (made once; older files get one now), so restarts and
# replicas sharing the volume count as one installation.
if bootstrap_document && bootstrap_document.instance_id.nil?
  bootstrap_document = bootstrap_store.ensure_instance_id || bootstrap_document
end
bootstrap_document.try { |document| JoobQUI::Bootstrap.apply(document) }
# Development and CI builds only (the rule of `TrustedKeys::OVERRIDE_ALLOWED`; never a release build): store a licence key read from stdin as if the server had
# connected to JoobQ, for local stacks without a portal (script/dev-console). It is verified like any other.
{% if !flag?(:release) || flag?(:dev_bypass) %}
  if ARGV == ["setup:import-license"]
    key = STDIN.gets_to_end.strip
    begin
      JoobQUI::Licensing::Settings.from_smart_token(key, public_keys: JoobQUI::Licensing::TrustedKeys.resolve || abort("No licence verification key is configured."))
    rescue ex : JoobQUI::Licensing::Failure
      abort "ERROR: the licence cannot be verified (#{ex.code})."
    end
    bootstrap_store.save(bootstrap_document.try(&.values) || {} of String => String, key)
    puts "Licence saved to #{bootstrap_store.path}."
    exit 0
  end
{% end %}

# `joobqui-selfhosted connect [--url URL] [--reconnect]`: connect by device code from a terminal (no browser needed on
# this host), in any build.
if ARGV.first? == "connect"
  exit JoobQUI::Bootstrap::Enrollment.connect_command(ARGV[1..], bootstrap_store, JoobQUI::Bootstrap::JoobQConnect.new, ENV)
end
# `joobqui-selfhosted disconnect --yes`: disables this server on the portal and forgets its licence.
if ARGV.first? == "disconnect"
  exit JoobQUI::Bootstrap::Enrollment.disconnect_command(ARGV[1..], bootstrap_store, JoobQUI::Bootstrap::JoobQConnect.new)
end

# A licence is needed except in a development build that skips licensing (`-Ddev_bypass` and
# JOOBQUI_LICENSE_DEV_BYPASS); there the wizard only asks for the connections.
license_required = !JoobQUI::Licensing::Settings.dev_bypass?
# A saved licence this binary cannot use (its signing key was retired, the file was changed) counts as none, so the
# wizard opens to sign in again instead of the server refusing to start.
wizard_document = bootstrap_document
if (document = bootstrap_document) && document.license && license_required
  usable = begin
    JoobQUI::Licensing::Settings.from_store(document)
    true
  rescue JoobQUI::Licensing::Failure
    STDERR.puts "WARNING: the saved licence cannot be used; sign in with JoobQ again in the setup page."
    false
  end
  wizard_document = JoobQUI::Bootstrap::Document.new(document.values, document.config_version) unless usable
end
# Variables of the old licence mode do nothing now: say so once, so an upgrade is not puzzling.
%w[JOOBQUI_LICENSE JOOBQUI_LICENSE_FILE JOOBQUI_LICENSE_PATH JOOBQUI_SAAS_ISSUER JOOBQUI_SAAS_ORGANIZATION_ID JOOBQUI_SAAS_CLIENT_ID JOOBQUI_SAAS_CLIENT_SECRET JOOBQUI_SAAS_CLIENT_SECRET_FILE].each do |name|
  STDERR.puts "WARNING: #{name} is no longer read: the server gets its licence by signing in with JoobQ in the setup page." if JoobQUI::Bootstrap.set?(ENV, name)
end
# Unattended install: a web process started with an enrollment token and no usable licence connects itself before
# anything else (the token is a secret: single use by default, short-lived, never logged, removed from this process's
# environment once tried). With the connections in the environment too, no wizard is shown at all. When it fails the
# server exits (JOOBQUI_SETUP=off) or opens the wizard saying why.
enrollment_problem = nil.as(String?)
enrollment_token = ENV[JoobQUI::Bootstrap::Enrollment::TOKEN_ENV]?.try(&.strip.presence)
ENV.delete(JoobQUI::Bootstrap::Enrollment::TOKEN_ENV)
ENV.delete("#{JoobQUI::Bootstrap::Enrollment::TOKEN_ENV}_FILE")
if enrollment_token && license_required && ARGV.empty? && wizard_document.try(&.license).nil?
  if origin = JoobQUI::Bootstrap::Enrollment.public_url(ENV, bootstrap_document)
    begin
      enrolled = JoobQUI::Bootstrap::Enrollment.enroll(bootstrap_store, JoobQUI::Bootstrap::JoobQConnect.new, enrollment_token,
        origin, ENV["JOOBQUI_DEPLOYMENT_NAME"]? || "", ENV, previous_license: bootstrap_document.try(&.license))
      JoobQUI::Bootstrap.apply(enrolled)
      bootstrap_document = wizard_document = enrolled
      STDOUT.puts "Connected to JoobQ with the enrollment token; the licence is saved in #{bootstrap_store.path}."
    rescue ex : JoobQUI::Bootstrap::Connector::Refused
      enrollment_problem = "Connecting with JOOBQUI_ENROLLMENT_TOKEN failed: #{ex.message} (#{ex.code})"
    rescue ex : JoobQUI::Bootstrap::Invalid
      enrollment_problem = "Connecting with JOOBQUI_ENROLLMENT_TOKEN failed: #{ex.message}"
    end
  else
    enrollment_problem = "JOOBQUI_ENROLLMENT_TOKEN is set, but JOOBQUI_PUBLIC_URL is not: set it to the https address the console is opened at."
  end
  if problem = enrollment_problem
    abort "ERROR: #{problem}" if JoobQUI::Bootstrap.wizard_disabled?(ENV)
    STDERR.puts "WARNING: #{problem} Opening the setup page instead."
  end
end
# Trial mode: no licence, but the organization's 14-day trial key is set (JOOBQ_PRO_LICENSE or its _FILE). The server
# then runs on that key alone, with no connection to the portal; the setup page opens only for missing connections.
trial_mode = license_required && wizard_document.try(&.license).nil? && !JoobQUI::Licensing::Settings.trial.nil?
STDOUT.puts "Starting in trial mode on the JoobQ Pro trial key (no licence connected)." if trial_mode && ARGV.empty?
if JoobQUI::Bootstrap.setup_required?(wizard_document, ARGV, license_required: license_required, trial: trial_mode)
  JoobQUI::Bootstrap::SetupServer.new(bootstrap_store, connector: JoobQUI::Bootstrap::JoobQConnect.new,
    license_required: license_required, enrollment_problem: enrollment_problem).run
  exit 0
end
# A licence saved without the secrets the setup page generates (connected there, then restarted before "Save and start"
# with the connections in the environment, so the page is not shown again): generate them now, as the page would.
if ARGV.empty? && !joined && bootstrap_document
  begin
    made = JoobQUI::Bootstrap.complete_secrets(bootstrap_store)
    STDOUT.puts "Generated #{made.join(", ")}; saved in #{bootstrap_store.path}." unless made.empty?
  rescue ex : JoobQUI::Bootstrap::Invalid
    abort "ERROR: SESSION_SECRET is not set and could not be generated: #{ex.message}"
  end
end
# The file's key is read; nothing this process starts needs it in its environment. The Settings page writes the file
# again (connections, the public address, a reconnected licence), so it keeps its own copy of the key.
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

# Every process of this binary runs only on a JoobQ Pro key issued to its own licence (`ProKeyBinding`); set before
# the initializers build any Pro object. A `-Ddev_bypass` build (local and CI only, never shipped, licensing skipped)
# leaves joobq-pro to read its key itself.
require "./services/licensing/pro_key_binding"
{% unless flag?(:dev_bypass) %}
  JoobQUI::Licensing::ProKeyBinding.enforce!
{% end %}

require "./app"
