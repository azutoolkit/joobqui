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
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_LICENSE JOOBQUI_SAAS_CLIENT_SECRET JOOBQUI_SDK_TOKEN]).try { |problem| abort problem }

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
