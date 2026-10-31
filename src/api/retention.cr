require "log"
require "random/secure"

module JoobQUI::Api
  # Removes data that has outlived its keeping period, from Redis, in small steps.
  #
  # Dead letters older than `JOOBQUI_DLQ_RETENTION_DAYS` are deleted (0 or unset: kept for ever, the default). Audit
  # events have their own knob (`JOOBQUI_AUDIT_RETENTION_DAYS`, see `AuditStore`) and run on their own schedule.
  # Finished workflow history is pruned only when `JOOBQUI_WORKFLOW_RETENTION_DAYS` is set (off by default): the engine's
  # `Client#prune` deletes runs that finished before the cutoff, with their history and search indexes, in one script
  # per run (open runs are never touched), and this class only decides when and how much. The keys are never removed
  # from outside the engine, which would leave its indexes pointing at nothing.
  #
  # Every instance runs this, so a run first takes a lease in Redis (`SET NX PX`, released only by its owner): of
  # several instances, one purges per interval and the rest do nothing. If the holder dies the lease expires by
  # itself. A run is bounded: at most `max_batches` steps of `batch` entries. Each step is one Lua script, so entries
  # are taken from the set and from the per-queue counts together, and a dead letter that someone re-drives while
  # the purge runs is either re-driven or removed, never both.
  class Retention
    LOG = ::Log.for("joobqui.retention")

    LEASE_KEY = "joobqui:retention:lease"
    # Set (no expiry) by any instance with an archive that runs a workflow pass: from then on an instance WITHOUT one skips the
    # pass instead of deleting runs unarchived. To switch the archive off on purpose, delete this key.
    ARCHIVE_KEY  = "joobqui:workflow_archive_configured"
    WORKFLOW_KEY = "joobqui:workflow_retention" # hash: at, removed (the last pass), total (all passes), shared by the instances
    DEAD_LETTER  = JoobQ::DeadLetterQueue::KEY
    COUNTS       = JoobQ::DeadLetterQueue::COUNTS

    DEFAULT_BATCH =    500
    MAX_BATCH     =   5000
    MAX_BATCHES   =     20
    DEFAULT_EVERY =     60 # minutes
    MAX_DAYS      = 36_500
    LEASE_FOR     = 5.minutes

    # Removes up to ARGV[2] dead letters scored strictly before ARGV[1] (unix ms), oldest first, and keeps the counts
    # exact. Returns how many.
    PURGE_OLD = JoobQ::DeadLetterQueue::QUEUE_OF + "\n" + <<-LUA
      local removed = 0
      local members = redis.call('ZRANGEBYSCORE', KEYS[1], '-inf', '(' .. ARGV[1], 'LIMIT', 0, tonumber(ARGV[2]))
      for _, member in ipairs(members) do
        if redis.call('ZREM', KEYS[1], member) == 1 then
          redis.call('HINCRBY', KEYS[2], queue_of(member), -1)
          removed = removed + 1
        end
      end
      return removed
      LUA

    RELEASE = "if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('DEL', KEYS[1]) end return 0"
    # Extends the lease while its owner still holds it (a long pass keeps it between batches).
    RENEW = "if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('PEXPIRE', KEYS[1], ARGV[2]) end return 0"

    # What to keep and how often to look. `dead_letters_after` nil: keep dead letters for ever; `workflows_after` nil: keep
    # finished workflows for ever.
    record Settings, dead_letters_after : Time::Span? = nil, batch : Int32 = DEFAULT_BATCH, every : Time::Span = DEFAULT_EVERY.minutes,
      workflows_after : Time::Span? = nil

    # `JOOBQUI_DLQ_RETENTION_DAYS` and `JOOBQUI_WORKFLOW_RETENTION_DAYS` (whole days, 1 up; 0 or unset keeps everything),
    # `JOOBQUI_RETENTION_BATCH` (1 to 5000, default 500) and `JOOBQUI_RETENTION_INTERVAL_MINUTES` (1 to 1440, default 60).
    # Anything else is a typo and, for the days, must not delete data: it is logged and retention stays off.
    def self.settings(read : String -> String? = ->(name : String) { ENV[name]? }) : Settings
      Settings.new(days(read.call("JOOBQUI_DLQ_RETENTION_DAYS")), number(read.call("JOOBQUI_RETENTION_BATCH"), "JOOBQUI_RETENTION_BATCH", DEFAULT_BATCH, 1, MAX_BATCH),
        number(read.call("JOOBQUI_RETENTION_INTERVAL_MINUTES"), "JOOBQUI_RETENTION_INTERVAL_MINUTES", DEFAULT_EVERY, 1, 1440).minutes,
        days(read.call("JOOBQUI_WORKFLOW_RETENTION_DAYS"), "JOOBQUI_WORKFLOW_RETENTION_DAYS"))
    end

    def self.days(value : String?, name : String = "JOOBQUI_DLQ_RETENTION_DAYS") : Time::Span?
      text = value.try(&.strip)
      return if text.nil? || text.empty? || text == "0"

      count = text.to_i?
      return count.days if count && count.in?(1..MAX_DAYS)

      LOG.warn { "#{name}=#{Api.clean(text, 40).inspect} is not a whole number of days from 1 to #{MAX_DAYS}; nothing is deleted" }
      nil
    end

    private def self.number(value : String?, name : String, default : Int32, min : Int32, max : Int32) : Int32
      text = value.try(&.strip)
      return default if text.nil? || text.empty?

      count = text.to_i?
      return count if count && count.in?(min..max)

      LOG.warn { "#{name}=#{Api.clean(text, 40).inspect} is not a whole number from #{min} to #{max}; using #{default}" }
      default
    end

    getter settings : Settings

    # `prune` deletes finished workflows older than the given time, at most the given number per call, and says how many
    # it deleted (the engine's `Client#prune`).
    #
    # With an `archive` (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`) the engine writes each run to it before deleting it, so every run `prune`
    # removes was archived: the pass counts them, and `archive_failures` says how many runs it left in place because they could
    # not be archived (this process's figure; the pass writes it where the other instances can read it).
    def initialize(@redis : ::Redis::PooledClient, @audit : AuditLog, @settings : Settings = Settings.new, @lease_for : Time::Span = LEASE_FOR,
                   @max_batches : Int32 = MAX_BATCHES, @prune : Proc(Time, Int32, Int32)? = nil, @archive : Bool = false,
                   @archive_failures : Proc(Array(JoobQPro::Workflows::ArchiveFailure))? = nil, @exists : Proc(String, Bool)? = nil,
                   @archive_dir : String? = nil)
      @owner = Random::Secure.hex(16)
      @lock = Sync::Mutex.new
      @stopping = Atomic(Bool).new(false)
      @stop = nil.as(::Channel(Nil)?)
      @finished = nil.as(::Channel(Nil)?)
    end

    # One pass: takes the lease (and does nothing, returning nil, if another instance holds it), removes what is due
    # in bounded steps and records one audit event with the total. Returns how many dead letters were removed.
    def run_once(now : Time = Time.utc) : Int64?
      keep = @settings.dead_letters_after || return 0_i64
      return unless acquire

      begin
        removed = purge_dead_letters(now - keep)
        @audit.record("system", "", "local", "dlq.retention", "older than #{keep.total_days.to_i} days", "#{removed} removed") if removed > 0
        removed
      ensure
        release
      end
    end

    # One pass over finished workflows, under the same lease (nil when another instance holds it, 0 when nothing is
    # configured). Records when it ran and how many it removed (for `GET /workflow-retention` and the metrics), and an
    # audit event when it removed any.
    def run_workflows_once(now : Time = Time.utc) : Int64?
      keep = @settings.workflows_after || return 0_i64
      prune = @prune || return 0_i64
      return unless acquire

      if !@archive && archive_elsewhere?
        begin
          skip_unarchived(keep)
        ensure
          release
        end
        return 0_i64
      end

      removed = 0_i64
      begin
        @redis.set(ARCHIVE_KEY, "1") if @archive                        # before anything is deleted
        prune_workflows(prune, now - keep) { |batch| removed += batch } # what was deleted is recorded even if a later batch fails
        removed
      ensure
        record_workflow_pass(now, keep, removed)
        release
      end
    end

    # Other instances archive and this one has no archive (a rolling deploy, a missing variable or volume): deleting now would
    # lose runs the archive was meant to keep.
    private def archive_elsewhere? : Bool
      @redis.get(ARCHIVE_KEY) == "1"
    end

    private def skip_unarchived(keep : Time::Span) : Nil
      LOG.error { "Workflow retention skipped: other instances archive finished workflows (JOOBQUI_WORKFLOW_ARCHIVE_DIR) but this one has no archive, so nothing was deleted. Set the variable here too, or delete #{ARCHIVE_KEY} in Redis to switch archiving off on purpose." }
      @redis.hincrby(WORKFLOW_KEY, "skipped", 1)
      @audit.record("system", "", "local", "workflow.retention", "older than #{keep.total_days.to_i} days",
        "skipped: other instances archive and this one has no archive; nothing was deleted", "failure")
    end

    # The runs an archive failed on that are still in Redis (the engine's list is per process and only grows), at most 100.
    private def unarchived : Array(JoobQPro::Workflows::ArchiveFailure)
      known = @archive_failures.try(&.call) || [] of JoobQPro::Workflows::ArchiveFailure
      known.select { |failure| (@exists.try(&.call(failure.run_id)) rescue true) != false }.last(100)
    end

    private def record_workflow_pass(now : Time, keep : Time::Span, removed : Int64) : Nil
      @redis.hset(WORKFLOW_KEY, {"at" => now.to_unix_ms.to_s, "removed" => removed.to_s})
      @redis.hincrby(WORKFLOW_KEY, "total", removed)
      if @archive
        @redis.hincrby(WORKFLOW_KEY, "archived", removed)
        left = unarchived
        shown = left.map do |failure|
          text = @archive_dir ? failure.message.gsub(@archive_dir.not_nil!, "<archive>") : failure.message
          Views::ArchiveFailure.new(Api.clean(failure.run_id, 512), Api.clean(JobPayload.redact_text(text), 300), failure.at)
        end
        @redis.hset(WORKFLOW_KEY, {"archive_failures" => left.size.to_s, "archive_failure_list" => shown.to_json})
        @audit.record("system", "", "local", "workflow.retention", "older than #{keep.total_days.to_i} days",
          "#{left.size} runs left in Redis because they could not be archived", "failure") unless left.empty?
      end
      @audit.record("system", "", "local", "workflow.retention", "older than #{keep.total_days.to_i} days", "#{removed} removed#{@archive ? ", archived" : ""}") if removed > 0
    rescue ex : ::Redis::Error
      LOG.error(exception: ex) { "Could not record the workflow retention pass (#{removed} removed)" }
    end

    # What the last pass did, for the API: `{at, removed}` of the latest pass and the total of all passes.
    def self.workflow_pass(redis : ::Redis::PooledClient) : {Views::RetentionRun?, Int64}
      fields = redis.hgetall(WORKFLOW_KEY)
      at, removed = fields["at"]?.try(&.to_i64?), fields["removed"]?.try(&.to_i64?)
      {at && removed ? Views::RetentionRun.new(at, removed) : nil, fields["total"]?.try(&.to_i64?) || 0_i64}
    end

    # What the archive did, as the last instance to hold the lease recorded it (the same for every instance that answers):
    # runs archived by all passes, the runs still unarchived and the newest of them, whether any instance has an archive,
    # and the passes an instance without one skipped.
    record ArchivePass, archived : Int64, failures : Int64, recent : Array(Views::ArchiveFailure), cluster : Bool, skipped : Int64

    def self.archive_pass(redis : ::Redis::PooledClient) : ArchivePass
      fields = redis.hgetall(WORKFLOW_KEY)
      recent = begin
        fields["archive_failure_list"]?.try { |json| Array(Views::ArchiveFailure).from_json(json) } || [] of Views::ArchiveFailure
      rescue JSON::ParseException | JSON::SerializableError
        [] of Views::ArchiveFailure
      end
      ArchivePass.new(fields["archived"]?.try(&.to_i64?) || 0_i64, fields["archive_failures"]?.try(&.to_i64?) || 0_i64, recent,
        redis.get(ARCHIVE_KEY) == "1", fields["skipped"]?.try(&.to_i64?) || 0_i64)
    end

    # Starts the background fiber (a no-op when nothing is configured or it already runs): a pass now, then one per
    # interval. A failing pass is logged and tried again at the next one.
    def start : self
      @lock.synchronize do
        return self if @stop || (@settings.dead_letters_after.nil? && (@settings.workflows_after.nil? || @prune.nil?))

        stop = ::Channel(Nil).new
        finished = ::Channel(Nil).new
        @stopping.set(false)
        @stop, @finished = stop, finished
        spawn(name: "retention") { loop_until(stop, finished) }
      end
      self
    end

    # Stops the fiber and waits for the pass it may be in the middle of.
    def stop : Nil
      @stopping.set(true)
      stop, finished = @lock.synchronize do
        pair = {@stop, @finished}
        @stop = @finished = nil
        pair
      end
      return unless stop && finished

      stop.close
      finished.receive?
    end

    def running? : Bool
      @lock.synchronize { !@stop.nil? }
    end

    private def loop_until(stop : ::Channel(Nil), finished : ::Channel(Nil)) : Nil
      loop do
        begin
          run_once
          run_workflows_once
        rescue ex
          LOG.error(exception: ex) { "Retention pass failed; will try again in #{@settings.every.total_minutes.to_i} minutes" }
        end
        select
        when stop.receive?
          break
        when timeout(@settings.every)
        end
      end
    ensure
      finished.close
    end

    private def purge_dead_letters(cutoff : Time) : Int64
      total = 0_i64
      @max_batches.times do
        removed = @redis.eval(PURGE_OLD, [DEAD_LETTER, COUNTS], [cutoff.to_unix_ms.to_s, @settings.batch.to_s]).as(Int64)
        total += removed
        break if removed < @settings.batch
      end
      total
    end

    # Runs batches until one comes up short, the limit is reached or the task is stopping, yielding each batch's count, and
    # keeps the lease alive between batches.
    private def prune_workflows(prune : Proc(Time, Int32, Int32), cutoff : Time, & : Int32 ->) : Nil
      @max_batches.times do
        break if @stopping.get

        removed = prune.call(cutoff, @settings.batch)
        yield removed
        break if removed < @settings.batch

        renew
      end
    end

    private def renew : Nil
      @redis.eval(RENEW, [LEASE_KEY], [@owner, @lease_for.total_milliseconds.to_i64.to_s])
    end

    private def acquire : Bool
      !@redis.set(LEASE_KEY, @owner, px: @lease_for.total_milliseconds.to_i64, nx: true).nil?
    end

    private def release : Nil
      @redis.eval(RELEASE, [LEASE_KEY], [@owner])
    rescue ex : ::Redis::Error
      LOG.warn { "Could not release the retention lease (it expires by itself): #{Api.clean(ex.message.to_s, 200)}" }
    end
  end
end
