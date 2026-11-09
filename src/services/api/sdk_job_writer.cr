module JoobQUI::Api
  # Writes SDK jobs onto their queues (or the delayed set), sealing `encrypt_fields`, honouring `unique_key`
  # deduplication and per-job `expires_ms` / `timeout_ms`, and waking the polls waiting on those queues.
  #
  # The gateway (`POST /sdk/jobs`, `POST /sdk/jobs/batch`) and the schedule runner (an `sdk_schedules:` entry) both
  # write through this one class, so a scheduled SDK job is byte-for-byte what an enqueued one is. The gateway keeps
  # its own audit row and push-callback dispatch; `store_jobs` returns the queues it announced so the caller can
  # dispatch those.
  class SdkJobWriter
    MIN_EXPIRES_MS =          1_000_i64
    MAX_EXPIRES_MS = 31_536_000_000_i64 # a year
    MIN_TIMEOUT_MS =              1_i64
    MAX_TIMEOUT_MS =     86_400_000_i64 # a day

    # The views one `store_jobs` produced and the distinct queues it pushed ready jobs onto (and announced). The
    # caller wakes nothing extra; it only needs `announced` to run its own push-callback dispatch.
    record Written, views : Array(Views::SdkJobEnqueued), announced : Array(String)

    # The Redis key of a job's uniqueness lock. Shared by the writer (which acquires it) and the gateway (which, for
    # the `until_executing`/`until_executed` modes, releases it at the right point in the job's lifecycle).
    def self.unique_lock_key(queue : String, unique_key : String) : String
      "joobq:unique:#{queue}:#{Digest::SHA256.hexdigest(unique_key)}"
    end

    # Releases a uniqueness lock, but only if `owner` (the holding job's jid) still owns it, so a later job that
    # re-acquired the same key after this one's lock expired is never freed by this one.
    UNIQUE_RELEASE = <<-LUA
      if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('DEL', KEYS[1]) end
      return 0
      LUA

    def self.release_unique(redis : ::Redis::PooledClient, lock_key : String, owner : String) : Nil
      redis.eval(UNIQUE_RELEASE, [lock_key], [owner])
    end

    def initialize(@redis : ::Redis::PooledClient, @notifier : SdkNotify)
    end

    # A Pro batch's record (`SdkBatches`), written in the same pipeline as its members and before them, so a member
    # that finishes always finds its batch.
    record BatchRecord, key : String, fields : Hash(String, String), ttl_ms : Int64

    # Stores every job in one pipeline and wakes the polls waiting on their queues. Returns the per-job views and the
    # queues that received a ready (non-delayed) job. With `batch_id`, each job document carries it (`SdkBatches#record`
    # counts the job when it ends); `batch` is that batch's record, written first in the same pipeline.
    def store_jobs(jobs : Array(Tuple(Endpoints::Sdk::EnqueueJobRequest, String)), batch_id : String? = nil,
                   batch : BatchRecord? = nil) : Written
      now = Time.utc.to_unix_ms
      views = [] of Views::SdkJobEnqueued
      ready = [] of Tuple(String, String)
      delayed = [] of Tuple(Int64, String)
      keys = nil.as(JoobQ::Encryption::Keys?)
      jobs.each do |req, jid|
        if unique_key = req.unique_key.try(&.strip.presence)
          ttl_ms = (req.unique_ttl_ms || 3_600_000_i64).clamp(1_000_i64, 604_800_000_i64)
          lock_key = SdkJobWriter.unique_lock_key(req.queue, unique_key)
          unless @redis.set(lock_key, jid, px: ttl_ms, nx: true)
            existing = @redis.get(lock_key)
            if existing
              views << Views::SdkJobEnqueued.new(existing, req.queue, "deduplicated")
              next
            end
            @redis.set(lock_key, jid, px: ttl_ms)
          end
        end
        keys ||= payload_keys(req) unless req.encrypt_fields.empty?
        raw = job_document(req, jid, now, keys, batch_id)
        delay = req.effective_delay_ms(now)
        if delay > 0
          delayed << {now + delay, raw}
          views << Views::SdkJobEnqueued.new(jid, req.queue, "scheduled")
        else
          ready << {req.queue, raw}
          views << Views::SdkJobEnqueued.new(jid, req.queue, "enqueued")
        end
      end
      return Written.new(views, [] of String) if ready.empty? && delayed.empty? && batch.nil?

      announced = ready.map(&.[0]).uniq!
      @redis.pipelined do |pipe|
        if batch
          pipe.hset(batch.key, batch.fields)
          pipe.pexpire(batch.key, batch.ttl_ms)
        end
        delayed.each { |at, raw| pipe.zadd(JoobQ::RedisStore::DELAYED_SET, at, raw) }
        ready.each { |queue, raw| pipe.rpush(queue, raw) }
        announced.each { |queue| @notifier.announce(pipe, queue) }
      end
      announced.each { |queue| @notifier.wake(queue) }
      Written.new(views, announced)
    end

    def payload_keys(req : Endpoints::Sdk::EnqueueJobRequest) : JoobQ::Encryption::Keys
      PayloadKeys.from_env || JoobQ.config.payload_keys || JoobQ::Encryption::Keys.from_env ||
        raise Invalid.new("encrypt_fields requested, but JOOBQUI_PAYLOAD_KEYS is not configured")
    end

    def job_document(req : Endpoints::Sdk::EnqueueJobRequest, jid : String, now : Int64, keys : JoobQ::Encryption::Keys?,
                     batch_id : String? = nil) : String
      payload_hash = req.payload.as_h?.try(&.dup) || {"value" => req.payload}
      if keys
        req.encrypt_fields.each do |field|
          if val = payload_hash[field]?
            # The JSON text, so the handler gets back the value's type: a string of digits stays a string.
            payload_hash[field] = JSON::Any.new(JoobQ::Encryption.seal(val.to_json, req.job_type, field, keys))
          end
        end
      end
      # The lifetime counts from when the job is due (after its delay or at run_at_ms), so a scheduled job is not
      # expired before it could run.
      ready = now + req.effective_delay_ms(now)
      expires_at = if ms = req.expires_ms
                     ready + ms.clamp(MIN_EXPIRES_MS, MAX_EXPIRES_MS)
                   else
                     ready + JoobQ.config.expires.total_milliseconds.to_i64
                   end
      job_doc = {
        "jid"            => JSON::Any.new(jid),
        "queue"          => JSON::Any.new(req.queue),
        "type"           => JSON::Any.new(req.job_type),
        "payload"        => JSON::Any.new(payload_hash),
        "context"        => JSON::Any.new(req.context),
        "encrypt_fields" => JSON::Any.new(req.encrypt_fields.map { |f| JSON::Any.new(f) }),
        "status"         => JSON::Any.new(req.effective_delay_ms(now) > 0 ? "scheduled" : "enqueued"),
        "retries"        => JSON::Any.new(req.max_retries.to_i64),
        "max_retries"    => JSON::Any.new(req.max_retries.to_i64),
        "enqueued_at"    => JSON::Any.new(now),
        "expires"        => JSON::Any.new(expires_at),
      }
      if timeout = req.timeout_ms
        job_doc["timeout_ms"] = JSON::Any.new(timeout.clamp(MIN_TIMEOUT_MS, MAX_TIMEOUT_MS))
      end
      # Carry the uniqueness lock so the gateway can release it at claim (until_executing) or on success
      # (until_executed). "while_locked" needs no release (it lives for its TTL), so it is not carried.
      if (uk = req.unique_key.try(&.strip.presence)) && req.unique_mode != "while_locked"
        job_doc["unique_lock"] = JSON::Any.new(SdkJobWriter.unique_lock_key(req.queue, uk))
        job_doc["unique_mode"] = JSON::Any.new(req.unique_mode)
      end
      # A Pro batch member: the gateway counts it in its batch when it completes or is dead-lettered.
      job_doc["batch_id"] = JSON::Any.new(batch_id) if batch_id
      JSON::Any.new(job_doc).to_json
    end
  end
end
