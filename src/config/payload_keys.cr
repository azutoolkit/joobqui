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

    # Hands the keys to the library. Returns whether any were set; with none set the library reads its own variables.
    def self.apply(env = ENV) : Bool
      keys = from_env(env)
      JoobQ.config.payload_keys = keys if keys
      !keys.nil?
    end

    # Whether sealing could work in this process: keys set above or in the library's variables. A malformed library
    # variable raises, as it would at the first job.
    def self.available? : Bool
      !(JoobQ.config.payload_keys || JoobQ::Encryption::Keys.from_env).nil?
    end

    # What is wrong, as `{text, malformed}`, or nil. `job_types` are the job classes the configured queues run.
    def self.problem(job_types : Array(String), env = ENV) : {String, Bool}?
      apply(env)
      encrypted = job_types.select { |name| Schedules::JobTypes.encrypted?(name) }.uniq!
      return if encrypted.empty? || available?

      {"#{encrypted.join(", ")} #{encrypted.size == 1 ? "has" : "have"} encrypted properties and a queue runs it, but no payload key is set. Set #{ENV_KEYS} (id:key entries, the first seals; try `openssl rand -base64 32` for a key), or remove the queue.", false}
    rescue ex : JoobQ::Encryption::Error
      {"#{ex.message}. Nothing can be sealed or opened until it is fixed (#{ENV_KEYS}: id:key entries, 32 byte keys as hex or base64).", true}
    end

    # At start-up. A malformed key stops any process (a clear line instead of a failure at the first job). Queues of
    # encrypted job classes without a key stop a worker, which JoobQ would refuse to start anyway with a stack trace;
    # the web process only warns, since it starts no queues (what it enqueues would be refused).
    def self.check!(worker : Bool, job_types : Array(String) = JoobQ.config.queues.values.map(&.job_type)) : Nil
      found = problem(job_types) || return
      text, malformed = found
      if malformed || worker
        STDERR.puts "ERROR: #{text}"
        exit 1
      end
      STDERR.puts "WARNING: #{text}"
    end
  end
end
