module JoobQUI::Api
  # Pro batches of SDK jobs (`POST /sdk/batches`, `GET /sdk/batches/:id`): a group of jobs with callback jobs that are
  # enqueued when the group reaches a point. joobq-pro's `Durable::Batches` needs JoobQ's delivery runtime and Crystal
  # callback classes, so the gateway keeps its own record, with the same rules:
  #
  # - a member is counted once, when it completes or is dead-lettered (a retry is not an outcome);
  # - `on_failure` is due at the first dead member, `on_complete` once every member is counted, `on_success` then too
  #   when none is dead;
  # - a callback is an ordinary SDK job, with `{"batch": {id, kind, total, succeeded, failed}}` set in its payload and
  #   the jid `batch-<sha256(id:kind)>`, which any worker of its queue runs.
  #
  # Each callback is written exactly once. Its whole job document is built at creation (validated like a job) and kept
  # in the record; the one Lua script that counts an outcome (`RECORD`) also marks a due callback fired, fills in its
  # `batch` summary, `enqueued_at` and `expires` (from Redis `TIME` and the callback's lifetime), RPUSHes it onto its
  # queue and publishes the gateway's wake-up, all in the same script. Nothing is written outside it, so a crash, a
  # timeout or a retried call can neither lose a callback nor write it twice; every call also writes any callback
  # that is due and not yet fired, so a retry of a call whose reply was lost is safe.
  #
  # The record is the hash `joobqui:sdk:batch:<id>` (`doc`, `total`, `succeeded`, `failed`, `ttl_ms`, `tok`,
  # `cb:<kind>`, `cbq:<kind>`, `cbx:<kind>`, `fired:<kind>`, `created_at`, `finished_at`) beside the member set
  # `<key>:members` and `<key>:outcomes` (jid => completed|dead). The three are written in one MULTI/EXEC with the
  # members and kept `ttl_ms` after the last outcome: at least 30 days, longer when a member is due later.
  class SdkBatches
    PREFIX        = "joobqui:sdk:batch:"
    MIN_TTL_MS    = 30_i64 * 86_400_000
    TTL_MARGIN_MS = 7_i64 * 86_400_000
    MAX_MEMBERS   = 1000
    KINDS         = {"on_failure", "on_success", "on_complete"}
    COMPLETED     = "completed"
    DEAD          = "dead"
    PLACEHOLDERS  = {"batch", "enqueued_at", "expires"}

    Log = ::Log.for("joobqui.sdk_batches")

    # KEYS: the record, its outcomes, its members. ARGV: the jid ("" to only write due callbacks), its outcome, the
    # batch id, this gateway's notifier id, the notification channel prefix, the prefix of a queue's list
    # (`JoobQ::Keys.queue("")`: a callback's queue is stored by name). Counts a member's outcome once (HSETNX;
    # a jid that is not a member is ignored), then writes every callback that is due and not yet fired. Returns `{}`
    # for an unknown batch, else `{succeeded, failed, total, queue, ...}` with the queues it pushed a callback onto.
    RECORD = <<-LUA
      if redis.call('EXISTS', KEYS[1]) == 0 then return {} end
      local t = redis.call('TIME')
      local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
      local function num(x) return string.format('%.0f', x) end
      local jid = ARGV[1]
      if jid ~= '' and redis.call('SISMEMBER', KEYS[3], jid) == 1 and redis.call('HSETNX', KEYS[2], jid, ARGV[2]) == 1 then
        redis.call('HINCRBY', KEYS[1], ARGV[2] == 'dead' and 'failed' or 'succeeded', 1)
        local ttl = redis.call('HGET', KEYS[1], 'ttl_ms')
        for i = 1, 3 do redis.call('PEXPIRE', KEYS[i], ttl) end
      end
      local total = tonumber(redis.call('HGET', KEYS[1], 'total')) or 0
      local s = tonumber(redis.call('HGET', KEYS[1], 'succeeded')) or 0
      local f = tonumber(redis.call('HGET', KEYS[1], 'failed')) or 0
      local out = {num(s), num(f), num(total)}
      local tok = redis.call('HGET', KEYS[1], 'tok') or ''
      local function put(doc, name, value)
        local ph = '"@@' .. tok .. ':' .. name .. '@@"'
        local i, j = string.find(doc, ph, 1, true)
        if not i then return doc end
        return string.sub(doc, 1, i - 1) .. value .. string.sub(doc, j + 1)
      end
      local function fire(kind)
        -- The push comes before the mark, and a queue that is some other kind of key is not pushed to: the callback
        -- stays unfired (reported back as `!<kind>` and logged), the member's outcome still counts, a later call tries again.
        local doc = redis.call('HGET', KEYS[1], 'cb:' .. kind)
        if not doc then return end
        if redis.call('HEXISTS', KEYS[1], 'fired:' .. kind) == 1 then return end
        local queue = redis.call('HGET', KEYS[1], 'cbq:' .. kind)
        if not queue then table.insert(out, '!' .. kind) return end
        local list = ARGV[6] .. queue
        local qtype = redis.call('TYPE', list)['ok']
        if qtype ~= 'none' and qtype ~= 'list' then table.insert(out, '!' .. kind) return end
        local lifetime = tonumber(redis.call('HGET', KEYS[1], 'cbx:' .. kind)) or 0
        doc = put(doc, 'batch', '{"id":' .. cjson.encode(ARGV[3]) .. ',"kind":"' .. kind .. '","total":' .. num(total) ..
          ',"succeeded":' .. num(s) .. ',"failed":' .. num(f) .. '}')
        doc = put(doc, 'enqueued_at', num(now))
        doc = put(doc, 'expires', num(now + lifetime))
        redis.call('RPUSH', list, doc)
        redis.call('HSET', KEYS[1], 'fired:' .. kind, num(now))
        redis.call('PUBLISH', ARGV[5] .. queue, ARGV[4])
        table.insert(out, queue)
      end
      if f > 0 then fire('on_failure') end
      if s + f >= total then
        redis.call('HSETNX', KEYS[1], 'finished_at', num(now))
        if f == 0 then fire('on_success') end
        fire('on_complete')
      end
      return out
      LUA
    RECORD_SHA = Digest::SHA1.hexdigest(RECORD)

    def initialize(@redis : ::Redis::PooledClient, @writer : SdkJobWriter, @notifier : SdkNotify)
    end

    def self.key(id : String) : String
      PREFIX + id
    end

    # The canonical form of a batch id, or nil when it is not a UUID (no key is built from anything else).
    def self.normalize(id : String) : String?
      UUID.parse?(id).try(&.to_s)
    end

    # The jid of a batch's callback.
    def self.callback_jid(id : String, kind : String) : String
      "batch-#{Digest::SHA256.hexdigest("#{id}:#{kind}")}"
    end

    # How long the record is kept after its last outcome (and after its creation): 30 days, or the latest time a member
    # can still end (its due time plus its lifetime) and a margin, whichever is longer.
    def self.ttl_ms(members : Array(Tuple(Endpoints::Sdk::EnqueueJobRequest, String)), now : Int64) : Int64
      latest = members.max_of? { |req, _| req.effective_delay_ms(now) + SdkJobWriter.lifetime_ms(req) } || 0_i64
      Math.max(MIN_TTL_MS, latest + TTL_MARGIN_MS)
    end

    # Writes the record (with each callback's finished job document) and the members in one MULTI/EXEC. The caller has
    # validated the request and chosen the id (a UUID).
    def create(id : String, req : Endpoints::Sdk::CreateBatchRequest,
               members : Array(Tuple(Endpoints::Sdk::EnqueueJobRequest, String))) : Views::SdkBatchCreated
      now = Time.utc.to_unix_ms
      ttl = SdkBatches.ttl_ms(members, now)
      token = Random::Secure.hex(16)
      fields = {
        "doc"        => {description: req.description, created_at: now}.to_json,
        "total"      => members.size.to_s,
        "succeeded"  => "0",
        "failed"     => "0",
        "created_at" => now.to_s,
        "ttl_ms"     => ttl.to_s,
        "tok"        => token,
      }
      req.callbacks.each do |kind, cb|
        fields["cb:#{kind}"] = callback_document(cb, id, kind, token, now)
        fields["cbq:#{kind}"] = cb.queue
        fields["cbx:#{kind}"] = SdkJobWriter.lifetime_ms(cb).to_s
      end
      key = SdkBatches.key(id)
      record = SdkJobWriter::BatchRecord.new(key, fields, key + ":members", members.map(&.[1]), ttl)
      written = @writer.store_jobs(members, batch_id: id, batch: record)
      Views::SdkBatchCreated.new(id, members.size, written.views)
    end

    # Counts `jid`'s outcome (`completed` or `dead`) in its batch, once, and writes the callbacks that became due, in one
    # script. A Redis failure propagates, so the caller keeps the job's outcome retryable; calling again is safe.
    def record(batch_id : String, jid : String, outcome : String) : Nil
      id = SdkBatches.normalize(batch_id)
      unless id
        Log.warn { "A job outcome named a batch id that is not a UUID (#{Api.clean(batch_id, 64).inspect}); not counted" }
        return
      end
      key = SdkBatches.key(id)
      reply = run([key, key + ":outcomes", key + ":members"], [jid, outcome, id, @notifier.id, SdkNotify::PREFIX, JoobQ::Keys.queue("")])
      if reply.empty?
        Log.warn { "An outcome of batch #{id} found no batch record (expired or never written); not counted" }
        return
      end
      unfired, queues = reply[3..].partition(&.starts_with?("!"))
      unfired.uniq.each do |kind|
        Log.error { "Batch #{id}: callback #{kind.lchop("!")} was not written: its queue is not a list key; it is tried again on the next outcome" }
      end
      queues.uniq.each { |queue| @notifier.wake(queue) } # the script published to the other instances
    end

    # The batch's progress, or nil when it is unknown (or past its TTL). A read: it writes nothing.
    def status(batch_id : String) : Views::SdkBatchStatus?
      id = SdkBatches.normalize(batch_id) || return
      names = ["doc", "total", "succeeded", "failed", "created_at", "finished_at"]
      values = @redis.hmget(SdkBatches.key(id), names)
      return nil if values.all?(&.nil?)
      fields = {} of String => String
      names.each_with_index { |name, i| values[i].try { |value| fields[name] = value.to_s } }
      doc = JSON.parse(fields["doc"]? || "{}")
      total = fields["total"]?.try(&.to_i?) || 0
      succeeded = fields["succeeded"]?.try(&.to_i?) || 0
      failed = fields["failed"]?.try(&.to_i?) || 0
      finished_at = fields["finished_at"]?.try(&.to_i64?)
      state = finished_at.nil? ? "pending" : (failed > 0 ? "complete" : "success")
      Views::SdkBatchStatus.new(id, doc["description"]?.try(&.as_s?), state, total,
        Math.max(0, total - succeeded - failed), succeeded, failed,
        fields["created_at"]?.try(&.to_i64?) || doc["created_at"]?.try(&.as_i64?) || 0_i64, finished_at)
    end

    # EVALSHA, sending the script's text only when Redis does not know it (NOSCRIPT).
    private def run(keys : Array(String), args : Array(String)) : Array(String)
      result = begin
        @redis.evalsha(RECORD_SHA, keys, args)
      rescue ex : ::Redis::Error
        raise ex unless ex.message.to_s.starts_with?("NOSCRIPT")
        @redis.eval(RECORD, keys, args)
      end
      result.is_a?(Array) ? result.map(&.to_s) : [] of String
    end

    # A callback's whole job document, as `SdkJobWriter` writes a job, with three placeholders the script fills in when
    # it fires: the payload's `batch` summary, `enqueued_at` and `expires`. A placeholder is a JSON string holding this
    # batch's random token, so no payload can contain one by chance (one that does is refused).
    private def callback_document(cb : Endpoints::Sdk::EnqueueJobRequest, id : String, kind : String, token : String,
                                  now : Int64) : String
      fields = @writer.job_fields(cb, SdkBatches.callback_jid(id, kind), now, nil)
      fields["payload"].as_h["batch"] = JSON::Any.new(placeholder(token, "batch"))
      fields["enqueued_at"] = JSON::Any.new(placeholder(token, "enqueued_at"))
      fields["expires"] = JSON::Any.new(placeholder(token, "expires"))
      json = JSON::Any.new(fields).to_json
      PLACEHOLDERS.each do |name|
        unless json.split(placeholder(token, name).to_json).size == 2
          raise Invalid.new("#{kind}: the callback could not be prepared; try again")
        end
      end
      json
    end

    private def placeholder(token : String, name : String) : String
      "@@#{token}:#{name}@@"
    end
  end
end
