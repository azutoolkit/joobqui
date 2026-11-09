require "../services/bootstrap/join"

module JoobQUI
  # The key the session cookies are signed and encrypted with. A short one can be guessed, and in production a guessed
  # key lets anyone forge a session, so the server refuses to start with one. Returns what is wrong, or nil.
  def self.session_secret_problem(secret : String?, environment : String? = ENV["CRYSTAL_ENV"]?) : String?
    return unless environment.try(&.strip.downcase) == "production"
    return "SESSION_SECRET is not set. In production it must be a random string of at least #{MIN_SECRET_LENGTH} characters (try `openssl rand -hex 32`)." if secret.nil? || secret.empty?
    if secret.size < MIN_SECRET_LENGTH
      return "SESSION_SECRET is #{secret.size} characters long. In production it must be at least #{MIN_SECRET_LENGTH} (try `openssl rand -hex 32`)."
    end
    return "SESSION_SECRET is not random: it is one character repeated. Use a random string (try `openssl rand -hex 32`)." if secret.strip.empty? || secret.chars.uniq.size == 1
    return
  end

  MIN_SECRET_LENGTH = 32

  # A `--worker` that joins its server by token (`Bootstrap::Join.requested?`): no HTTP server, no sessions, and no way to
  # get the web process's secret (the bundle never carries it). Any other `--worker` shares the web process's
  # environment and keeps the rule.
  def self.session_secret_exempt?(argv : Array(String), env : Hash(String, String) | ENV.class = ENV) : Bool
    Bootstrap::Join.requested?(argv, env)
  end
end

# Loaded before anything connects to a database, so a deployment with a weak secret stops at once and says why. A
# `--worker` that joined by token needs none (it serves no HTTP and has no sessions).
JoobQUI.session_secret_problem(ENV["SESSION_SECRET"]?).try do |problem|
  next if JoobQUI.session_secret_exempt?(ARGV)
  STDERR.puts problem
  exit 1
end

# The environment decides whether the production rules above apply. A deployment that forgot to set it (a hosted
# database, a platform's app name) is probably production without the checks.
if ENV["CRYSTAL_ENV"]?.try(&.strip.presence).nil? && (ENV["FLY_APP_NAME"]? || ENV["DATABASE_URL"]?.try { |url| !url.matches?(%r{@(localhost|127\.0\.0\.1|\[::1\])[:/]}) })
  STDERR.puts "WARNING: CRYSTAL_ENV is not set, but this looks like a deployment. Set CRYSTAL_ENV=production to enforce the production checks (a strong SESSION_SECRET, ...)."
end
