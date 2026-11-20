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

    # A Pro batch's record (`SdkBatches`): its hash and its member set, written in one MULTI/EXEC with its members, so
    # a batch exists with all of its members or not at all.
    record BatchRecord, key : String, fields : Hash(String, String), members_key : String, jids : Array(String),
      ttl_ms : Int64

    # Stores every job in one pipeline and wakes the polls waiting on their queues. Returns the per-job views and the
    # queues that received a ready (non-delayed) job. With `batch_id`, each job document carries it (`SdkBatches#record`
    # counts the job when it ends); `batch` is that batch's record, written with the jobs in one transaction
    # (MULTI/EXEC) instead of a pipeline.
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
      if batch
        @redis.multi do |tx|
          tx.hset(batch.key, batch.fields)
          tx.sadd(batch.members_key, batch.jids.map(&.as(::Redis::RedisValue))) unless batch.jids.empty?
          tx.pexpire(batch.key, batch.ttl_ms)
          tx.pexpire(batch.members_key, batch.ttl_ms)
          write(tx, delayed, ready, announced)
        end
      else
        @redis.pipelined { |pipe| write(pipe, delayed, ready, announced) }
      end
      announced.each { |queue| @notifier.wake(queue) }
      Written.new(views, announced)
    end

    private def write(pipe, delayed : Array(Tuple(Int64, String)), ready : Array(Tuple(String, String)),
                      announced : Array(String)) : Nil
      delayed.each { |at, raw| pipe.zadd(JoobQ::RedisStore::DELAYED_SET, at, raw) }
      ready.each { |queue, raw| pipe.rpush(JoobQ::Keys.queue(queue), raw) }
      announced.each { |queue| @notifier.announce(pipe, queue) }
    end

    # How long a job lives once it is due: its `expires_ms` (clamped), else JoobQ's configured lifetime.
    def self.lifetime_ms(req : Endpoints::Sdk::EnqueueJobRequest) : Int64
      req.expires_ms.try(&.clamp(MIN_EXPIRES_MS, MAX_EXPIRES_MS)) || JoobQ.config.expires.total_milliseconds.to_i64
    end

    def payload_keys(req : Endpoints::Sdk::EnqueueJobRequest) : JoobQ::Encryption::Keys
      PayloadKeys.from_env || JoobQ.config.payload_keys || JoobQ::Encryption::Keys.from_env ||
        raise Invalid.new("encrypt_fields requested, but JOOBQUI_PAYLOAD_KEYS is not configured")
    end

    def job_document(req : Endpoints::Sdk::EnqueueJobRequest, jid : String, now : Int64, keys : JoobQ::Encryption::Keys?,
                     batch_id : String? = nil) : String
      JSON::Any.new(job_fields(req, jid, now, keys, batch_id)).to_json
    end

    # The fields of the job document `job_document` writes (`SdkBatches` builds a callback's document from them).
    def job_fields(req : Endpoints::Sdk::EnqueueJobRequest, jid : String, now : Int64, keys : JoobQ::Encryption::Keys?,
                   batch_id : String? = nil) : Hash(String, JSON::Any)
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
      expires_at = now + req.effective_delay_ms(now) + SdkJobWriter.lifetime_ms(req)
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
        "v"              => JSON::Any.new(JoobQ::Job::FORMAT_VERSION.to_i64), # the stored format JoobQ reads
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
      job_doc
    end
  end
end
