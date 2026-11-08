require "json"

# A lightweight diagnostic path before legacy configuration/engine initialization.
if ARGV == ["version"]
  puts({
    joobqui:        "0.1.0",
    crystal:        Crystal::VERSION,
    mode:           "self-hosted",
    authentication: "local",
    licensing:      "smart_token",
    # "compiled": licences verify only against keys compiled in (the rule of `Licensing::TrustedKeys::OVERRIDE_ALLOWED`,
    # repeated here because this path runs before anything is loaded). The release image build asserts it.
    license_keys: {{ (!flag?(:release) || flag?(:dev_bypass)) ? "overridable" : "compiled" }},
  }.to_json)
  exit 0
end

# The self-hosted configuration supports Docker secret files (*_FILE).
require "./initializers/secret_files"
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SDK_TOKEN]).try { |problem| abort problem }

# What the setup wizard saved on the data volume (the connections, the public URL, the generated secrets) fills
# every setting the environment leaves unset. Without it, and without DATABASE_URL, the web process runs the setup
# wizard instead of the server and restarts itself into the server when the wizard is finished.
require "./services/bootstrap/joobq_connect"
bootstrap_store = JoobQUI::Bootstrap::Store.default
bootstrap_document = begin
  bootstrap_store.load
rescue ex : JoobQUI::Bootstrap::Invalid
  abort "ERROR: #{ex.message}"
end
bootstrap_document.try { |document| JoobQUI::Bootstrap.apply(document) }
# Development and CI builds only (the rule of `TrustedKeys::OVERRIDE_ALLOWED`; never a release build): store a licence key read from stdin as if the server had
# signed in with JoobQ, for local stacks without a browser (script/dev-console). It is verified like any other.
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
if JoobQUI::Bootstrap.setup_required?(wizard_document, ARGV, license_required: license_required)
  JoobQUI::Bootstrap::SetupServer.new(bootstrap_store, connector: JoobQUI::Bootstrap::JoobQConnect.new,
    license_required: license_required).run
  exit 0
end
# The file's key is read; nothing this process starts needs it. Code that opens the store again later in this process
# (none today) must keep its own copy of the key before this line.
ENV.delete(JoobQUI::Bootstrap::Store::KEY_ENV)

if ARGV.first?.try(&.starts_with?("sdk:")) || ARGV.includes?("--demo-worker")
  ENV["SESSION_SECRET"] ||= "sdk-cli-ephemeral-session-secret-0123456789abcdef"
end

# Every process of this binary runs only on a JoobQ Pro key issued to its own licence (`ProKeyBinding`); set before
# the initializers build any Pro object. A `-Ddev_bypass` build (local and CI only, never shipped, licensing skipped)
# leaves joobq-pro to read its key itself.
require "./services/licensing/pro_key_binding"
{% unless flag?(:dev_bypass) %}
  JoobQUI::Licensing::ProKeyBinding.enforce!
{% end %}

require "./app"
