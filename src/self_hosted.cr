require "json"

# A lightweight diagnostic path before legacy configuration/engine initialization.
if ARGV == ["version"]
  puts({joobqui: JoobQUI::VERSION, azu: Azu::VERSION, crystal: Crystal::VERSION, authentication: "saas", licensing: "required", license_mode: "authly", license_trust: "oidc_jwks"}.to_json)
  exit 0
end

# The preserved self-hosted configuration also supports Docker secret files.
require "./initializers/secret_files"
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SAAS_CLIENT_SECRET JOOBQUI_SDK_TOKEN]).try { |problem| abort problem }

if ARGV.first?.try(&.starts_with?("sdk:"))
  ENV["SESSION_SECRET"] ||= "sdk-cli-ephemeral-session-secret-0123456789abcdef"
end

require "./app"
