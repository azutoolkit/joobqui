require "json"

# A lightweight diagnostic path before legacy configuration/engine initialization.
if ARGV == ["version"]
  puts({joobqui: JoobQUI::VERSION, azu: Azu::VERSION, crystal: Crystal::VERSION, authentication: "saas", licensing: "required", license_mode: JoobQUI::Licensing::ProofVerifier::EXPECTED_MODE, license_trust: JoobQUI::Licensing::ProofVerifier::EMBEDDED_KEYS.empty? ? "missing" : "embedded"}.to_json)
  exit 0
end

# The preserved self-hosted configuration also supports Docker secret files.
%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SAAS_CLIENT_SECRET].each do |name|
  if file = ENV["#{name}_FILE"]?
    if ENV.has_key?(name)
      STDERR.puts "Set either #{name} or #{name}_FILE."
      exit 1
    end
    begin
      ENV[name] = File.read(file).strip
      ENV.delete("#{name}_FILE")
    rescue
      STDERR.puts "Cannot read #{name}_FILE."
      exit 1
    end
  end
end

require "./app"
