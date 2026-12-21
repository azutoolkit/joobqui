require "./bootstrap/store"

module JoobQUI::Bootstrap
  # Secrets the server makes for itself when setup completes, so an operator never has to: the session key, the key
  # that seals stored secrets (second factors, notification channels) and the job payload key.
  def self.generated_secrets : Hash(String, String)
    {
      "SESSION_SECRET"       => Random::Secure.hex(32),
      "JOOBQUI_SECRETS_KEY"  => Random::Secure.hex(32),
      "JOOBQUI_PAYLOAD_KEYS" => "k1:#{Base64.strict_encode(Random::Secure.random_bytes(32))}",
    }
  end

  # Names that are always written by the server itself, never typed in the wizard.
  GENERATED = %w[SESSION_SECRET JOOBQUI_SECRETS_KEY JOOBQUI_PAYLOAD_KEYS]
  # Every name a payload key is read from (JoobQUI's, its earlier name, JoobQ's own): when one is set, a generated key
  # would become the sealing key and stop opening what the existing one sealed.
  PAYLOAD_KEY_NAMES = %w[JOOBQUI_PAYLOAD_KEYS JOOBQUI_PAYLOAD_KEY JOOBQ_PAYLOAD_KEYS JOOBQ_PAYLOAD_KEY]

  # The generated secrets that do not clash with what *env* already provides: no payload key when any payload key
  # name is set, and no secrets key when a SESSION_SECRET is (an existing deployment's secrets key defaults to it).
  def self.secrets_to_generate(env : Hash(String, String) | ENV.class) : Hash(String, String)
    generated_secrets.reject do |name, _|
      set?(env, name) ||
        (name == "JOOBQUI_PAYLOAD_KEYS" && PAYLOAD_KEY_NAMES.any? { |other| set?(env, other) }) ||
        (name == "JOOBQUI_SECRETS_KEY" && set?(env, "SESSION_SECRET"))
    end
  end

  # A server whose connections come from the environment (so the setup page is not shown), with no SESSION_SECRET in
  # the environment or in its bootstrap file, whether it has a file or not: without this the start would stop on the
  # missing SESSION_SECRET. Generates what the page would have, saves it in the bootstrap file (made when there is none,
  # else beside what was saved before) and fills *env*. Does nothing once SESSION_SECRET exists: a server that has run
  # has one, and must get no new key that would stop opening what it sealed. Under the data directory's lock, reading
  # the file again, so replicas sharing the volume and starting together end with the same secrets. Returns the names it
  # filled; raises `Invalid` when it cannot save.
  def self.complete_secrets(store : Store, env : Hash(String, String) | ENV.class = ENV) : Array(String)
    return [] of String if set?(env, "SESSION_SECRET")
    document = store.locked do
      current = store.load
      next current if current && current.values.has_key?("SESSION_SECRET") # another instance made them a moment ago
      store.save((current.try(&.values) || {} of String => String).merge(secrets_to_generate(env)))
    end
    apply(document, env).select { |name| GENERATED.includes?(name) }
  end

  # A variable counts as set only with a value: `NAME=` (compose's `${NAME:-}`) is unset.
  def self.set?(env : Hash(String, String) | ENV.class, name : String) : Bool
    !env[name]?.try(&.strip.presence).nil?
  end

  # Opting out of the wizard: `JOOBQUI_SETUP=off` starts the server from the environment alone. It still needs
  # PostgreSQL: without DATABASE_URL the web process stops and says so (`JoobQUI.database_missing`).
  def self.wizard_disabled?(env : Hash(String, String) | ENV.class) : Bool
    %w[off false 0 no].includes?(env["JOOBQUI_SETUP"]?.try(&.strip.downcase))
  end

  # The setting that shows the environment configures the server already, so the wizard is not needed: PostgreSQL
  # holds the accounts, so a server without it cannot be signed in to. Redis may be the default (localhost:6379) and
  # need no setting; a Redis address alone (REDIS_URL, REDIS_HOST) is shown on the page as set, and the page asks for
  # PostgreSQL.
  CONFIGURED_BY = %w[DATABASE_URL]

  @@from_environment = Set(String).new
  @@document : Document?
  @@operator = Set(String).new

  # Remembers every name the operator's environment sets (with a value), before the bootstrap file or the saved
  # settings fill anything in: the console shows those as locked ("set by the environment").
  def self.remember_environment(env : Hash(String, String) | ENV.class = ENV) : Nil
    @@operator = env.to_h.compact_map { |name, value| value.strip.empty? ? nil : name }.to_set
    @@original = env.to_h
  end

  @@original = {} of String => String

  # The environment the operator started this process with (before the file and the saved settings filled it in): a
  # restart from the console starts again from it, so the saved values are read afresh and none of them passes for the
  # operator's own (which would lock it).
  def self.original_environment : Hash(String, String)
    @@original
  end

  def self.operator_environment : Set(String)
    @@operator
  end

  # The names the operator set in the process environment: they win over what the wizard saved, and the console
  # shows them as locked.
  def self.from_environment : Set(String)
    @@from_environment
  end

  # The document this process started with (nil without a bootstrap file).
  def self.document : Document?
    @@document
  end

  # Fills every name of *document* that *env* does not already have, and records which names *env* had. Returns the
  # names it filled.
  def self.apply(document : Document, env : Hash(String, String) | ENV.class = ENV) : Array(String)
    filled = [] of String
    document.values.each do |name, value|
      if set?(env, name)
        @@from_environment << name
      else
        env[name] = value
        filled << name
      end
    end
    @@document = document
    filled
  end

  # Whether this process must run the setup wizard instead of the server: the web process of the self-hosted binary,
  # unless `JOOBQUI_SETUP=off`, when nothing says where PostgreSQL is (not the environment, not what the wizard saved).
  # A `--worker` and a command-line task never do.
  def self.setup_required?(document : Document?, argv : Array(String), env : Hash(String, String) | ENV.class = ENV) : Bool
    return false unless argv.empty?
    return false if wizard_disabled?(env)
    CONFIGURED_BY.none? { |name| set?(env, name) || document.try(&.values.has_key?(name)) }
  end
end
