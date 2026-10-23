require "json"

module JoobQUI::Api
  # Reads and changes individual jobs wherever they sit: a queue's list (waiting), its processing list, the delayed
  # set (delayed and retrying) and the dead-letter set.
  #
  # Redis has no index by jid, so finding a job means reading the list or set it is in. Every such read is bounded:
  # `SEARCH_CAP` entries per call, read inside one Lua script so no payload leaves Redis except the matches. Nothing
  # here uses KEYS or SCAN; processing lists are read by name, from the queues the catalog knows.
  class JobBrowser
    SEARCH_CAP     = 20_000
    RETRY_SCAN_CAP =  5_000
    CHUNK          =    200

    DELAYED    = JoobQ::RedisStore::DELAYED_SET
    DEAD       = JoobQ::DeadLetterQueue::KEY
    PROCESSING = "joobq:processing" # the store keeps this one private: "joobq:processing:<queue>"

    # Returns {entries scanned, 1 if the whole key was read, the entries whose jid is wanted}.
    SCAN = <<-LUA
      local kind = redis.call('TYPE', KEYS[1]).ok
      if kind ~= ARGV[1] then return {0, 1, {}} end

      local wanted = {}
      for i = 3, #ARGV do wanted[ARGV[i]] = true end
      local cap = tonumber(ARGV[2])
      local found, scanned, whole = {}, 0, 0
      while scanned < cap do
        local n = math.min(500, cap - scanned)
        local chunk
        if kind == 'list' then
          chunk = redis.call('LRANGE', KEYS[1], scanned, scanned + n - 1)
        else
          chunk = redis.call('ZRANGE', KEYS[1], scanned, scanned + n - 1)
        end
        for _, member in ipairs(chunk) do
          local jid = string.match(member, '"jid":"([^"]*)"')
          if jid and wanted[jid] then found[#found + 1] = member end
        end
        scanned = scanned + #chunk
        if #chunk < n then whole = 1 break end
      end
      return {scanned, whole, found}
    LUA

    # Takes a delayed job out of the delayed set and puts it on its queue (ARGV[1] is the stored entry, ARGV[2] the
    # entry to queue). 0 when someone else got there first, -1 when the queue's key holds something that is not a list.
    RUN_NOW = <<-LUA
      local kind = redis.call('TYPE', KEYS[2]).ok
      if kind ~= 'list' and kind ~= 'none' then return -1 end
      if redis.call('ZREM', KEYS[1], ARGV[1]) == 1 then
        redis.call('RPUSH', KEYS[2], ARGV[2])
        return 1
      end
      return 0
    LUA

    # A job found in Redis, as stored (`member` is what must be given back to remove it).
    record Found, state : JobState, queue : String, member : String, job : JSON::Any

    private record Place, state : JobState, key : String, kind : String, queue : String?

    def initialize(@redis : Redis::PooledClient, @catalog : QueueCatalog, @dead : JoobQ::DeadLetterQueue)
    end

    # --- lists -------------------------------------------------------------------------------------------

    # One page of `state`'s jobs from `offset`. Waiting jobs need their `queue`; processing ones take it as a filter.
    def page(state : JobState, queue : String?, offset : Int32, limit : Int32) : Views::JobPage
      raise Invalid.new("Dead jobs are listed at /dlq") if state.dead?
      raise Invalid.new("queue is required for waiting jobs") if state.waiting? && queue.nil?

      rows, truncated = fetch(state, queue, offset, limit + 1)
      more = rows.size > limit
      Views::JobPage.new(rows.first(limit), more ? Cursor.encode(offset + limit) : nil, total(state, queue), truncated)
    end

    private def fetch(state : JobState, queue : String?, offset : Int32, count : Int32) : {Array(Views::Job), Bool}
      case state
      in .waiting?    then {waiting(queue.not_nil!, offset, count), false}
      in .processing? then {processing(queue, offset, count), false}
      in .delayed?    then {delayed(offset, count), false}
      in .retrying?   then retrying(offset, count)
      in .dead?       then {[] of Views::Job, false}
      end
    end

    # Next to run first: workers take from the tail of the list (BRPOPLPUSH), and new jobs are pushed on to it.
    private def waiting(queue : String, offset : Int32, count : Int32) : Array(Views::Job)
      members = @redis.lrange(queue, -(offset + count), -(offset + 1)).map(&.to_s).reverse!
      members.compact_map { |member| Views::Job.from(member, JobState::Waiting, queue) }
    end

    # Most recently claimed first.
    private def processing(queue : String?, offset : Int32, count : Int32) : Array(Views::Job)
      rows = [] of Views::Job
      skip = offset
      (queue ? [queue] : @catalog.names).each do |name|
        break if rows.size >= count

        key = "#{PROCESSING}:#{name}"
        length = @redis.llen(key).to_i
        (skip -= length; next) if skip >= length

        take = count - rows.size
        @redis.lrange(key, skip, skip + take - 1).each do |member|
          Views::Job.from(member.to_s, JobState::Processing, name).try { |job| rows << job }
        end
        skip = 0
      end
      rows
    end

    # Soonest first.
    private def delayed(offset : Int32, count : Int32) : Array(Views::Job)
      scored(@redis.zrange(DELAYED, offset, offset + count - 1, with_scores: true)).compact_map do |member, score|
        Views::Job.from(member, status_of(member) == "retrying" ? JobState::Retrying : JobState::Delayed, "", score)
      end
    end

    # The delayed set has no index by status, so this reads at most `RETRY_SCAN_CAP` entries from its start. Past
    # that, `truncated` is true: later retries are not listed.
    private def retrying(offset : Int32, count : Int32) : {Array(Views::Job), Bool}
      rows = [] of Views::Job
      skip = offset
      read = 0
      while read < RETRY_SCAN_CAP
        chunk = scored(@redis.zrange(DELAYED, read, read + CHUNK - 1, with_scores: true))
        return {rows, false} if chunk.empty?

        chunk.each do |member, score|
          next unless status_of(member) == "retrying"
          (skip -= 1; next) if skip > 0

          Views::Job.from(member, JobState::Retrying, "", score).try { |job| rows << job }
          return {rows, false} if rows.size >= count
        end
        read += CHUNK
        return {rows, false} if chunk.size < CHUNK
      end
      {rows, true}
    end

    private def total(state : JobState, queue : String?) : Int64?
      case state
      in .waiting?    then @redis.llen(queue.not_nil!)
      in .processing? then (queue ? [queue] : @catalog.names).sum(0_i64) { |name| @redis.llen("#{PROCESSING}:#{name}") }
      in .delayed?    then @redis.zcard(DELAYED)
      in .retrying?   then nil
      in .dead?       then nil
      end
    end

    private def scored(raw : Array) : Array({String, Int64})
      raw.each_slice(2).map { |(member, score)| {member.to_s, score.to_s.to_f.to_i64} }.to_a
    end

    # The stored status in lower case (it is serialized as the enum's name), found without parsing the whole payload.
    private def status_of(member : String) : String
      match = member.match(/"status":"([A-Za-z]+)"/)
      match ? match[1].downcase : ""
    end

    # --- lookup ------------------------------------------------------------------------------------------

    # The job with this jid, searching queues' waiting and processing lists, then delayed and dead jobs, up to
    # `SEARCH_CAP` entries. The flag is false when the search stopped at the cap before reading everything.
    def find(jid : String) : {Found?, Bool}
      places = @catalog.names.flat_map do |name|
        [Place.new(JobState::Processing, "#{PROCESSING}:#{name}", "list", name), Place.new(JobState::Waiting, name, "list", name)]
      end
      places << Place.new(JobState::Delayed, DELAYED, "zset", nil)
      places << Place.new(JobState::Dead, DEAD, "zset", nil)

      found, complete = locate(places, [jid])
      {found.first?, complete}
    end

    def view(found : Found) : Views::Job?
      score = found.state.scheduled? ? @redis.zscore(DELAYED, found.member).try(&.to_s.to_f.to_i64) : nil
      Views::Job.from(found.member, found.state, found.queue, score)
    end

    # The entries of `jids` that are in the place `state` names (and `queue`, for waiting and processing jobs).
    private def locate_in(state : JobState, queue : String?, jids : Array(String)) : {Array(Found), Bool}
      places = case state
               in .waiting?             then [Place.new(state, queue.not_nil!, "list", queue)]
               in .processing?          then (queue ? [queue] : @catalog.names).map { |name| Place.new(state, "#{PROCESSING}:#{name}", "list", name) }
               in .delayed?, .retrying? then [Place.new(state, DELAYED, "zset", nil)]
               in .dead?                then [Place.new(state, DEAD, "zset", nil)]
               end
      locate(places, jids)
    end

    private def locate(places : Array(Place), jids : Array(String)) : {Array(Found), Bool}
      missing = jids.to_set
      found = [] of Found
      budget = SEARCH_CAP
      complete = true

      places.each do |place|
        break if missing.empty?
        (complete = false; break) if budget <= 0

        scanned, whole, members = scan(place, missing, budget)
        budget -= scanned
        complete = false unless whole
        members.each do |member|
          entry = found_in(place, member) || next
          next unless missing.delete(entry.job["jid"].as_s)

          found << entry
        end
      end
      {found, complete}
    end

    private def scan(place : Place, wanted : Set(String), budget : Int32) : {Int32, Bool, Array(String)}
      reply = @redis.eval(SCAN, [place.key], [place.kind, budget.to_s] + wanted.to_a).as(Array)
      {reply[0].as(Int64).to_i, reply[1].as(Int64) == 1, reply[2].as(Array).map(&.to_s)}
    end

    private def found_in(place : Place, member : String) : Found?
      job = JSON.parse(member)
      fields = job.as_h? || return
      return unless fields["jid"]?.try(&.as_s?)

      queue = place.queue || fields["queue"]?.try(&.as_s?) || return
      state = place.state
      state = status_of(member) == "retrying" ? JobState::Retrying : JobState::Delayed if state.scheduled?
      Found.new(state, queue, member, job)
    rescue JSON::ParseException
      nil
    end

    # --- changes -----------------------------------------------------------------------------------------

    # Runs delayed and retrying jobs now by putting them on their queue; dead ones are re-driven. Waiting jobs are
    # already queued and processing ones are held by a worker: both are `unsupported`.
    def retry(state : JobState, queue : String?, jids : Array(String)) : Views::JobOutcome
      return Views::JobOutcome.from(@dead.redrive(jids)) if state.dead?

      act(state, queue, jids) do |found, tally|
        if state.scheduled?
          run_now(found, tally)
        else
          tally.unsupported << found.job["jid"].as_s
        end
      end
    end

    def delete(state : JobState, queue : String?, jids : Array(String)) : Views::JobOutcome
      return Views::JobOutcome.from(@dead.purge(jids)) if state.dead?

      act(state, queue, jids) do |found, tally|
        removed = state.scheduled? ? @redis.zrem(DELAYED, found.member) : @redis.lrem(list_key(state, found.queue), 1, found.member)
        removed == 1 ? (tally.succeeded += 1) : tally.conflicted << found.job["jid"].as_s
      end
    end

    private class Tally
      property succeeded = 0
      getter unsupported = [] of String
      getter conflicted = [] of String
    end

    private def act(state : JobState, queue : String?, jids : Array(String), & : Found, Tally ->) : Views::JobOutcome
      jids = jids.uniq
      found, _ = locate_in(state, queue, jids)
      tally = Tally.new
      found.each { |entry| yield entry, tally }
      Views::JobOutcome.new(tally.succeeded, jids - found.map { |f| f.job["jid"].as_s }, tally.unsupported, tally.conflicted)
    end

    private def run_now(found : Found, tally : Tally) : Nil
      jid = found.job["jid"].as_s
      fields = found.job.as_h.dup
      fields["status"] = JSON::Any.new("Enqueued") # as the store's own scheduler does when a delayed job falls due
      case @redis.eval(RUN_NOW, [DELAYED, found.queue], [found.member, JSON::Any.new(fields).to_json])
      when  1 then tally.succeeded += 1
      when -1 then tally.unsupported << jid # its queue name is not a queue
      else         tally.conflicted << jid
      end
    end

    private def list_key(state : JobState, queue : String) : String
      state.processing? ? "#{PROCESSING}:#{queue}" : queue
    end
  end
end
