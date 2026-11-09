module JoobQUI::Api
  # Pro batches of SDK jobs (`POST /sdk/batches`, `GET /sdk/batches/:id`): a group of jobs with callback jobs that are
  # enqueued when the group reaches a point. joobq-pro's `Durable::Batches` needs JoobQ's delivery runtime and Crystal
  # callback classes, so the gateway keeps its own record, with the same rules:
  #
  # - a member is counted once, when it completes or is dead-lettered (a retry is not an outcome);
  # - `on_failure` is due at the first dead member, `on_complete` once every member is counted, `on_success` then too
  #   when none is dead; each fires once (claimed with `HSETNX fired:<kind>`);
  # - a callback is an ordinary SDK job, with `{"batch": {id, kind, total, succeeded, failed}}` merged into its payload
  #   and the jid `batch-<sha256(batch:kind)>`, which any worker of its queue runs.
  #
  # The record is the hash `joobqui:sdk:batch:<id>` (`doc`, `total`, `succeeded`, `failed`, `cb:<kind>`, `fired:<kind>`,
  # `created_at`, `finished_at`) beside `joobqui:sdk:batch:<id>:outcomes` (jid => completed|dead), both kept 30 days
  # after the last outcome. The gateway calls `record` wherever a job document with a `batch_id` ends: a completion,
  # a failure with no retry left, the lease reaper's dead letter, an expired job. A callback whose write fails is not
  # marked fired: the next outcome or a read of the batch (`status`) writes it.
  class SdkBatches
    PREFIX      = "joobqui:sdk:batch:"
    TTL_MS      = 30_i64 * 86_400_000
    MAX_MEMBERS = 1000
    KINDS       = {"on_failure", "on_success", "on_complete"}
    COMPLETED   = "completed"
    DEAD        = "dead"

    Log = ::Log.for("joobqui.sdk_batches")

    # Counts one member's outcome (ARGV[1] the jid, "" to only look for due callbacks) and claims the callbacks that are
    # now due. Returns `{succeeded, failed, total, kind, callback_json, ...}`, or `{}` for an unknown batch or a jid
    # already counted.
    RECORD = <<-LUA
      if redis.call('EXISTS', KEYS[1]) == 0 then return {} end
      local now = ARGV[4]
      if ARGV[1] ~= '' then
        if redis.call('HSETNX', KEYS[2], ARGV[1], ARGV[2]) == 0 then return {} end
        if ARGV[2] == 'dead' then
          redis.call('HINCRBY', KEYS[1], 'failed', 1)
        else
          redis.call('HINCRBY', KEYS[1], 'succeeded', 1)
        end
        redis.call('PEXPIRE', KEYS[1], ARGV[3])
        redis.call('PEXPIRE', KEYS[2], ARGV[3])
      end
      local total = tonumber(redis.call('HGET', KEYS[1], 'total')) or 0
      local s = tonumber(redis.call('HGET', KEYS[1], 'succeeded')) or 0
      local f = tonumber(redis.call('HGET', KEYS[1], 'failed')) or 0
      local out = {tostring(s), tostring(f), tostring(total)}
      local function claim(kind)
        local cb = redis.call('HGET', KEYS[1], 'cb:' .. kind)
        if cb and redis.call('HSETNX', KEYS[1], 'fired:' .. kind, now) == 1 then
          table.insert(out, kind)
          table.insert(out, cb)
        end
      end
      if f > 0 then claim('on_failure') end
      if s + f >= total then
        redis.call('HSETNX', KEYS[1], 'finished_at', now)
        if f == 0 then claim('on_success') end
        claim('on_complete')
      end
      return out
      LUA

    def initialize(@redis : ::Redis::PooledClient, @writer : SdkJobWriter)
    end

    def self.key(id : String) : String
      PREFIX + id
    end

    # The jid of a batch's callback: the same for every attempt to write it.
    def self.callback_jid(id : String, kind : String) : String
      "batch-#{Digest::SHA256.hexdigest("#{id}:#{kind}")}"
    end

    # Writes the record and the members in one pipeline (the record first). The caller has validated the request.
    def create(req : Endpoints::Sdk::CreateBatchRequest, members : Array(Tuple(Endpoints::Sdk::EnqueueJobRequest, String))) : Views::SdkBatchCreated
      id = UUID.random.to_s
      now = Time.utc.to_unix_ms
      fields = {
        "doc"        => {description: req.description, created_at: now}.to_json,
        "total"      => members.size.to_s,
        "succeeded"  => "0",
        "failed"     => "0",
        "created_at" => now.to_s,
      }
      req.callbacks.each { |kind, cb| fields["cb:#{kind}"] = cb.to_json }
      written = @writer.store_jobs(members, batch_id: id, batch: SdkJobWriter::BatchRecord.new(SdkBatches.key(id), fields, TTL_MS))
      Views::SdkBatchCreated.new(id, members.size, written.views)
    end

    # Counts `jid`'s outcome (`completed` or `dead`) in its batch, once, and writes the callbacks that became due. A
    # Redis failure here propagates, so the caller can keep the job's outcome retryable; a callback that cannot be
    # written is logged and left for the next outcome or read.
    def record(batch_id : String, jid : String, outcome : String) : Nil
      fire(run(batch_id, jid, outcome), batch_id)
    end

    # The batch's progress, or nil when it is unknown (or older than 30 days after its last outcome). Writes any callback
    # an earlier attempt could not.
    def status(batch_id : String) : Views::SdkBatchStatus?
      fire(run(batch_id, "", ""), batch_id)
      fields = @redis.hgetall(SdkBatches.key(batch_id))
      return nil if fields.empty?
      doc = JSON.parse(fields["doc"]? || "{}")
      total = fields["total"]?.try(&.to_i?) || 0
      succeeded = fields["succeeded"]?.try(&.to_i?) || 0
      failed = fields["failed"]?.try(&.to_i?) || 0
      finished_at = fields["finished_at"]?.try(&.to_i64?)
      state = finished_at.nil? ? "pending" : (failed > 0 ? "complete" : "success")
      Views::SdkBatchStatus.new(batch_id, doc["description"]?.try(&.as_s?), state, total,
        Math.max(0, total - succeeded - failed), succeeded, failed,
        fields["created_at"]?.try(&.to_i64?) || doc["created_at"]?.try(&.as_i64?) || 0_i64, finished_at)
    end

    private def run(batch_id : String, jid : String, outcome : String) : Array(String)
      key = SdkBatches.key(batch_id)
      result = @redis.eval(RECORD, [key, key + ":outcomes"], [jid, outcome, TTL_MS.to_s, Time.utc.to_unix_ms.to_s])
      result.is_a?(Array) ? result.map(&.to_s) : [] of String
    end

    private def fire(reply : Array(String), batch_id : String) : Nil
      return if reply.size < 3
      succeeded, failed, total = reply[0], reply[1], reply[2]
      reply[3..].each_slice(2) do |pair|
        next unless pair.size == 2
        kind = pair[0]
        begin
          cb = Endpoints::Sdk::EnqueueJobRequest.from_json(pair[1])
          @writer.store_jobs([{callback(cb, batch_id, kind, total.to_i, succeeded.to_i, failed.to_i), SdkBatches.callback_jid(batch_id, kind)}])
        rescue ex
          Log.warn(exception: ex) { "Could not enqueue the #{kind} callback of batch #{batch_id}; a later outcome or read retries it" }
          @redis.hdel(SdkBatches.key(batch_id), "fired:#{kind}") rescue nil
        end
      end
    end

    # The callback job: its own fields, with the batch's summary merged into its payload (a payload that is not an object
    # is kept under `value`, as `SdkJobWriter` keeps it).
    private def callback(cb : Endpoints::Sdk::EnqueueJobRequest, batch_id : String, kind : String, total : Int32,
                         succeeded : Int32, failed : Int32) : Endpoints::Sdk::EnqueueJobRequest
      payload = cb.payload.as_h?.try(&.dup) || {"value" => cb.payload}
      payload["batch"] = JSON.parse({id: batch_id, kind: kind, total: total, succeeded: succeeded, failed: failed}.to_json)
      Endpoints::Sdk::EnqueueJobRequest.new(cb.queue, cb.job_type, JSON::Any.new(payload), cb.context, nil, cb.max_retries,
        cb.delay_ms, cb.encrypt_fields, cb.unique_key, cb.unique_ttl_ms, cb.expires_ms, cb.timeout_ms, cb.run_at_ms,
        cb.unique_mode)
    end
  end
end
