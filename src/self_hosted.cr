require "json"

# A lightweight diagnostic path before legacy configuration/engine initialization.
if ARGV == ["version"]
  puts({joobqui: JoobQUI::VERSION, azu: Azu::VERSION, crystal: Crystal::VERSION, authentication: "saas", licensing: "required", license_mode: JoobQUI::Licensing::ProofVerifier::EXPECTED_MODE, license_trust: JoobQUI::Licensing::ProofVerifier::EMBEDDED_KEYS.empty? ? "missing" : "embedded"}.to_json)
  exit 0
end

# The preserved self-hosted configuration also supports Docker secret files.
require "./config/secret_files"
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SAAS_CLIENT_SECRET]).try { |problem| abort problem }

require "./app"
