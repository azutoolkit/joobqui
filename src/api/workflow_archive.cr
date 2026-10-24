require "log"

module JoobQUI::Api
  # The optional archive of finished workflows (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`): with it, retention
  # (`JOOBQUI_WORKFLOW_RETENTION_DAYS`) writes each run to a gzip JSON file there before it deletes the run from Redis, and
  # a run that cannot be written stays in Redis. Off unless the directory is set.
  #
  # Archived histories hold what the runs held, so by default (`JOOBQUI_WORKFLOW_ARCHIVE_REDACT` unset or true) they are
  # redacted on the way in: the values of secret-looking keys (`JobPayload::SECRET_KEYS`, by substring, as everywhere else) and
  # the secrets in error texts are masked in every event, and the stored state keeps no input, output, error, signal or
  # search attribute. That is the masking the console applies, not removal of personal data. **A redacted archive cannot be
  # replayed.** With `false` the payloads are archived as they were (the API still masks what it returns) and replay works;
  # then the directory is as sensitive as Redis, which is why it is created `0700` and its files `0600`.
  #
  # The directory is local to the instance that runs retention (the one holding the retention lease): use a persistent volume,
  # and a shared one if several instances should see every file.
  class WorkflowArchive
    include JoobQPro::Workflows

    LOG = ::Log.for("joobqui.workflow_archive")

    # A setting that cannot work stops the start with a message that names it (retention must never run unarchived by accident).
    class ConfigError < Exception; end

    DEFAULT_MAX_RUNS  =  50_000
    MAX_RUNS          = 200_000              # trimming opens the header of every file each 100 writes, so the count is bounded
    DEFAULT_MAX_BYTES = 16_i64 * 1024 * 1024 # of JSON per run, before compression
    MIN_BYTES         = 64_i64 * 1024
    MAX_BYTES         = 64_i64 * 1024 * 1024 # the library's default; reading a run holds it decoded in memory (several times its size), two at once at most

    getter archive : FileArchive
    getter dir : String
    getter? redacted : Bool
    getter max_runs : Int32
    getter max_bytes : Int64

    def initialize(@dir : String, @redacted : Bool = true, @max_runs : Int32 = DEFAULT_MAX_RUNS, @max_bytes : Int64 = DEFAULT_MAX_BYTES)
      @archive = if @redacted
                   FileArchive.new(@dir, @max_runs, max_bytes: @max_bytes, event_redactor: WorkflowArchive.event_redactor, state_redactor: Redaction.strip_state)
                 else
                   FileArchive.new(@dir, @max_runs, max_bytes: @max_bytes)
                 end
    end

    # `JOOBQUI_WORKFLOW_ARCHIVE_DIR` (unset or empty: no archive), `JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS` (1 to 200,000, default
    # 50,000: the oldest files go beyond it), `JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES` (65,536 to 67,108,864, default 16 MiB: a
    # bigger run is not archived and stays in Redis) and `JOOBQUI_WORKFLOW_ARCHIVE_REDACT` (true unless `false`, 0, no or off).
    # A number that is not one is said once and the default is used; the directory must be one that can be written, or the
    # start stops.
    def self.from_env(read : String -> String? = ->(name : String) { ENV[name]? }) : WorkflowArchive?
      dir = read.call("JOOBQUI_WORKFLOW_ARCHIVE_DIR").try(&.strip.presence) || return
      path = File.expand_path(dir)
      prepare(path)
      redact = redact?(read.call("JOOBQUI_WORKFLOW_ARCHIVE_REDACT"))
      unless redact
        LOG.warn { "JOOBQUI_WORKFLOW_ARCHIVE_REDACT is off: archived histories keep their payloads in #{Api.clean(path, 200)} (files 0600), and every viewer of the console can read them (masked by key) through /workflow-archive" }
      end
      new(path, redact,
        number(read.call("JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS"), "JOOBQUI_WORKFLOW_ARCHIVE_MAX_RUNS", DEFAULT_MAX_RUNS.to_i64, 1_i64, MAX_RUNS.to_i64).to_i,
        number(read.call("JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES"), "JOOBQUI_WORKFLOW_ARCHIVE_MAX_BYTES", DEFAULT_MAX_BYTES, MIN_BYTES, MAX_BYTES))
    end

    # Redaction stays on unless it is switched off in so many words; a typo does not publish payloads.
    def self.redact?(value : String?) : Bool
      text = value.try(&.strip.downcase)
      return true if text.nil? || text.empty? || {"true", "1", "yes", "on"}.includes?(text)
      return false if {"false", "0", "no", "off"}.includes?(text)

      LOG.warn { "JOOBQUI_WORKFLOW_ARCHIVE_REDACT=#{Api.clean(text, 40).inspect} is not true or false; archived histories are redacted" }
      true
    end

    # Masks the values of secret-looking keys with the library's masker (by substring, like `JobPayload.secret_key?`), then
    # runs the console's own redaction over what is left (sealed values, `key=value` secrets and DSNs in error texts).
    def self.event_redactor : Redaction::EventHook
      masker = Redaction.mask(JobPayload::SECRET_KEYS, substring: true)
      ->(event : HistoryEvent) do
        masked = masker.call(event)
        HistoryEvent.new(masked.type, JobPayload.redact(masked.data), masked.step_id, masked.attempt, masked.ts, masked.seq)
      end
    end

    private def self.prepare(path : String) : Nil
      existed = Dir.exists?(path)
      Dir.mkdir_p(path, 0o700)
      raise ConfigError.new("JOOBQUI_WORKFLOW_ARCHIVE_DIR #{Api.clean(path, 200).inspect} is not a directory") unless File.directory?(path)
      raise ConfigError.new("JOOBQUI_WORKFLOW_ARCHIVE_DIR #{Api.clean(path, 200).inspect} is not writable by this process") unless File::Info.writable?(path)
      # A directory we made is private; one that was already there is the operator's, so it is only reported.
      if existed && (File.info(path).permissions.value & 0o077) != 0
        LOG.warn { "JOOBQUI_WORKFLOW_ARCHIVE_DIR #{Api.clean(path, 200).inspect} exists and is readable by others (mode #{File.info(path).permissions.value.to_s(8)}); archived histories can hold payloads: chmod 700 it" }
      end
    rescue ex : File::Error
      raise ConfigError.new("JOOBQUI_WORKFLOW_ARCHIVE_DIR #{Api.clean(path, 200).inspect} cannot be used: #{Api.clean(ex.message.to_s, 200)}")
    end

    private def self.number(value : String?, name : String, default : Int64, min : Int64, max : Int64) : Int64
      text = value.try(&.strip)
      return default if text.nil? || text.empty?

      count = text.to_i64?
      return count if count && count >= min && count <= max

      LOG.warn { "#{name}=#{Api.clean(text, 40).inspect} is not a whole number from #{min} to #{max}; using #{default}" }
      default
    end
  end
end
