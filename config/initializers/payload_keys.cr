require "joobq"

module JoobQUI
  # The keys for `encrypted_property` job arguments, which the JoobQ library seals and opens itself (see
  # `JoobQ::Encryption`). JoobQUI only decides where the keys come from and refuses to start with a setup that cannot work.
  #
  # `JOOBQUI_PAYLOAD_KEYS` is a comma separated list of `id:key` entries, the first one sealing and every one opening
  # (the id is 1 to 16 of `a-z 0-9 _ -`, the key is 32 bytes as 64 hex digits or base64, `openssl rand -base64 32`; a
  # bare key without an id gets the id `default`). `JOOBQUI_PAYLOAD_KEY` is the same format and what earlier versions
  # read, so a value that worked there works unchanged. When neither is set the library's own `JOOBQ_PAYLOAD_KEYS` /
  # `JOOBQ_PAYLOAD_KEY` apply. Changing any of them needs a restart.
  module PayloadKeys
    ENV_KEYS = "JOOBQUI_PAYLOAD_KEYS"
    ENV_KEY  = "JOOBQUI_PAYLOAD_KEY"

    # The keys the environment gives, nil when none of our variables is set. Raises `Encryption::ConfigurationError`
    # (its message names the variable, never the key) for a malformed value.
    def self.from_env(env = ENV) : JoobQ::Encryption::Keys?
      {ENV_KEYS, ENV_KEY}.each do |name|
        text = env[name]?.try(&.strip.presence) || next
        return JoobQ::Encryption::Keys.parse(text, name)
      end
      nil
    end

    ENV_PLAINTEXT = "JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS"

    # Whether a worker may run a job whose encrypted property is stored in plain text (written before it was encrypted).
    # Off by default: with it on, anyone who can write to Redis could put a plain `sealed_email` job there and have it run,
    # which the sealed form is meant to rule out. Turn it on only while draining jobs written before a property was encrypted.
    def self.plaintext_allowed?(env = ENV) : Bool
      %w[1 true yes on].includes?(env[ENV_PLAINTEXT]?.try(&.strip.downcase))
    end

    # Hands the keys and the plain-text policy to the library. Returns whether any keys were set; with none set the
    # library reads its own variables.
    def self.apply(env = ENV) : Bool
      keys = from_env(env)
      JoobQ.config.payload_keys = keys if keys
      JoobQ.config.allow_plaintext_payloads = plaintext_allowed?(env)
      !keys.nil?
    end

    # Whether sealing could work: keys in `env`, set already, or in the library's variables. A malformed value raises, as
    # it would at the first job. Changes nothing.
    def self.available?(env = ENV) : Bool
      !(from_env(env) || JoobQ.config.payload_keys || JoobQ::Encryption::Keys.from_env).nil?
    end

    # What is wrong, as `{text, malformed}`, or nil. `job_types` are the job classes the configured queues and schedules use.
    def self.problem(job_types : Array(String), env = ENV) : {String, Bool}?
      encrypted = job_types.select { |name| Schedules::JobTypes.encrypted?(name) }.uniq!
      return if encrypted.empty? || available?(env)

      {"#{encrypted.join(", ")} #{encrypted.size == 1 ? "has" : "have"} encrypted properties and a queue or schedule uses it, but no payload key is set. Set #{ENV_KEYS} (id:key entries, the first seals; try `openssl rand -base64 32` for a key), or remove the queue or schedule.", false}
    rescue ex : JoobQ::Encryption::Error
      {malformed_text(ex), true}
    end

    private def self.malformed_text(ex : Exception) : String
      "#{ex.message}. Nothing can be sealed or opened until it is fixed (#{ENV_KEYS}: id:key entries, 32 byte keys as hex or base64)."
    end

    # The job classes the loaded configuration runs: those of its queues and those its `schedulers:` entries name.
    def self.configured_job_types(config : JoobQ::Configure = JoobQ.config) : Array(String)
      config.queues.values.map(&.job_type) + config.scheduler_configs.flat_map do |scheduler|
        scheduler[:cron_jobs].map { |job| job[:job] } + scheduler[:recurring_jobs].map { |job| job[:job] }
      end
    end

    # At start-up. A malformed key stops any process (a clear line instead of a failure at the first job). A queue or
    # schedule of an encrypted job class without a key stops a worker, which JoobQ would refuse to start anyway with a stack
    # trace; the web process only warns, since it starts no queues (what it enqueues would be refused).
    def self.check!(worker : Bool, job_types : Array(String) = configured_job_types, env = ENV) : Nil
      begin
        apply(env)
      rescue ex : JoobQ::Encryption::Error
        STDERR.puts "ERROR: #{malformed_text(ex)}"
        exit 1
      end
      found = problem(job_types, env) || return
      text, malformed = found
      if malformed || worker
        STDERR.puts "ERROR: #{text}"
        exit 1
      end
      STDERR.puts "WARNING: #{text}"
    end
  end
end
