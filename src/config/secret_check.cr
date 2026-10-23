module JoobQUI
  # The key the session cookies are signed and encrypted with. A short one can be guessed, and in production a guessed
  # key lets anyone forge a session, so the server refuses to start with one. Returns what is wrong, or nil.
  def self.session_secret_problem(secret : String?, environment : String? = ENV["CRYSTAL_ENV"]?) : String?
    return unless environment.try(&.strip.downcase) == "production"
    return "SESSION_SECRET is not set. In production it must be a random string of at least #{MIN_SECRET_LENGTH} characters (try `openssl rand -hex 32`)." if secret.nil? || secret.empty?
    return if secret.size >= MIN_SECRET_LENGTH

    "SESSION_SECRET is #{secret.size} characters long. In production it must be at least #{MIN_SECRET_LENGTH} (try `openssl rand -hex 32`)."
  end

  MIN_SECRET_LENGTH = 32
end

# Loaded before anything connects to a database, so a deployment with a weak secret stops at once and says why.
JoobQUI.session_secret_problem(ENV["SESSION_SECRET"]?).try do |problem|
  STDERR.puts problem
  exit 1
end
