module JoobQUI::Api
  # Reads and changes individual jobs wherever they sit: a queue's list (waiting), its processing list, the delayed
  # set (delayed and retrying) and the dead-letter set.
  #
  # Redis has no index by jid, so finding a job means reading the list or set it is in. Every such read is bounded:
  # `SEARCH_CAP` entries per request, read `SCAN_CALL` at a time by a Lua script that returns only the matches, so no
  # call blocks Redis for long and no payload leaves it unless it matched. Nothing here uses KEYS; a queue's processing
  # lists are found by one SCAN per request (`processing_places`), as JoobQ finds them, from the queues the catalog knows.
  class JobBrowser
    SEARCH_CAP     = 20_000
    PLACE_CAP      =  5_000 # what one place of several may use, so a huge set cannot starve the others
    SCAN_CALL      =  2_000
    RETRY_SCAN_CAP =  5_000
    CHUNK          =    200

    DELAYED    = JoobQ::RedisStore::DELAYED_SET
    DEAD       = JoobQ::DeadLetterQueue::KEY
    PROCESSING = "joobq:processing" # the store keeps this one private: "joobq:processing:<queue>[:<owner>]"
    RETRY_LOCK = "joobq:retry_lock" # "joobq:retry_lock:<jid>", which the store sets while a job retries

    # Reads `ARGV[3]` entries from position `ARGV[2]` of the key and returns {entries read, 1 if that was the end,
    # the entries whose jid is among ARGV[4..]}. Lists are read from the head, where workers take from; sets
    # ascending (delayed) or newest first (dead), as they are listed.
    SCAN = <<-LUA
      local kind = ARGV[1]
      local expected = kind == 'list' and 'list' or 'zset'
      if redis.call('TYPE', KEYS[1]).ok ~= expected then return {0, 1, {}} end

      local wanted = {}
      for i = 4, #ARGV do wanted[ARGV[i]] = true end
      local from, count = tonumber(ARGV[2]), tonumber(ARGV[3])
      local chunk
      if kind == 'list' then
        chunk = redis.call('LRANGE', KEYS[1], from, from + count - 1)
      elseif kind == 'zrev' then
        chunk = redis.call('ZREVRANGE', KEYS[1], from, from + count - 1)
      else
        chunk = redis.call('ZRANGE', KEYS[1], from, from + count - 1)
      end
      local found = {}
      for _, member in ipairs(chunk) do
        local jid = string.match(member, '"jid":"([^"]*)"')
        if jid and wanted[jid] then found[#found + 1] = member end
      end
      return {#chunk, #chunk < count and 1 or 0, found}
    LUA

    # Takes a delayed job out of the delayed set and puts it on its queue (ARGV[1] is the stored entry, ARGV[2] the
    # entry to queue), clearing its retry lock as the dead-letter re-drive does. 0 when someone else got there
    # first, -1 when the queue's key holds something that is not a list.
    RUN_NOW = <<-LUA
      local kind = redis.call('TYPE', KEYS[2]).ok
      if kind ~= 'list' and kind ~= 'none' then return -1 end
      if redis.call('ZREM', KEYS[1], ARGV[1]) == 1 then
        redis.call('RPUSH', KEYS[2], ARGV[2])
        redis.call('DEL', KEYS[3])
        return 1
      end
      return 0
    LUA

    SCAN_SHA    = Digest::SHA1.hexdigest(SCAN)
    RUN_NOW_SHA = Digest::SHA1.hexdigest(RUN_NOW)

    # A job found in Redis, as stored (`member` is what must be given back to remove it).
    record Found, state : JobState, queue : String, member : String, job : JSON::Any do
      def jid : String
        job["jid"].as_s
      end
    end

    private record Place, state : JobState, key : String, kind : String, queue : String?

    def initialize(@redis : ::Redis::PooledClient, @catalog : QueueCatalog, @dead : JoobQ::DeadLetterQueue)
    end

    # --- lists -------------------------------------------------------------------------------------------

    # One page of `state`'s jobs from `offset`. Waiting jobs need their `queue`; processing ones take it as a filter.
    # For retrying jobs the cursor is a position in the delayed set, not a count of retrying jobs: the next page
    # carries on reading from where this one stopped.
    def page(state : JobState, queue : String?, offset : Int32, limit : Int32) : Views::JobPage
      raise Invalid.new("Dead jobs are listed at /dlq") if state.dead?
      raise Invalid.new("queue is required for waiting jobs") if state.waiting? && queue.nil?
      return retrying(offset, limit) if state.retrying?

      places = state.processing? ? processing_places(queue) : [] of {String, String} # read once for the rows and the total
      rows = fetch(state, queue, places, offset, limit + 1)
      more = rows.size > limit
      Views::JobPage.new(rows.first(limit), more ? Cursor.encode(offset + limit) : nil, total(state, queue, places), false)
    end

    private def fetch(state : JobState, queue : String?, places : Array({String, String}), offset : Int32, count : Int32) : Array(Views::Job)
      case state
      in .waiting?          then waiting(queue.not_nil!, offset, count)
      in .processing?       then processing(places, offset, count)
      in .delayed?          then delayed(offset, count)
      in .retrying?, .dead? then [] of Views::Job
      end
    end

    # Next to run first: producers push to the tail and workers take the head (JoobQ 0.6+, BLMOVE ... LEFT).
    private def waiting(queue : String, offset : Int32, count : Int32) : Array(Views::Job)
      members = @redis.lrange(queue, offset, offset + count - 1).map(&.to_s)
      members.compact_map { |member| Views::Job.from(member, JobState::Waiting, queue) }
    end

    # Most recently claimed first, list by list.
    private def processing(places : Array({String, String}), offset : Int32, count : Int32) : Array(Views::Job)
      rows = [] of Views::Job
      skip = offset
      places.each do |key, name|
        break if rows.size >= count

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

    # The delayed set has no index by status, so retrying jobs are picked out as the set is read from `position`.
    # A page reads at most `RETRY_SCAN_CAP` entries; if that was not enough to fill it, `truncated` is true and the
    # cursor continues from where the reading stopped.
    private def retrying(position : Int32, limit : Int32) : Views::JobPage
      rows = [] of Views::Job
      read = 0
      while read < RETRY_SCAN_CAP
        chunk = scored(@redis.zrange(DELAYED, position + read, position + read + CHUNK - 1, with_scores: true))
        chunk.each_with_index do |(member, score), i|
          next unless status_of(member) == "retrying"
          # The one after the last row of the page proves there is more, and is where the next page starts.
          return Views::JobPage.new(rows, Cursor.encode(position + read + i), nil, false) if rows.size == limit

          Views::Job.from(member, JobState::Retrying, "", score).try { |job| rows << job }
        end
        read += chunk.size
        return Views::JobPage.new(rows, nil, nil, false) if chunk.size < CHUNK
      end
      Views::JobPage.new(rows, Cursor.encode(position + read), nil, true)
    end

    private def total(state : JobState, queue : String?, places : Array({String, String})) : Int64?
      case state
      in .waiting?          then @redis.llen(queue.not_nil!)
      in .processing?       then places.sum(0_i64) { |key, _| @redis.llen(key) }
      in .delayed?          then @redis.zcard(DELAYED)
      in .retrying?, .dead? then nil
      end
    end

    # `{key, queue}` of every processing list of `queue`, or of every known queue, queue by queue: JoobQ's shared
    # (pre-0.6) list and each owner's (`<shared>:<owner>`), sorted, then the tasks SDK workers hold. One SCAN pass
    # finds JoobQ's lists; a key belongs to the longest known queue name it starts with, so the lists of a known queue
    # `default:x` are not also counted for `default`.
    private def processing_places(queue : String?) : Array({String, String})
      names = @catalog.names
      wanted = queue ? [queue] : names
      known = (names + wanted).to_set
      keys = Hash(String, Array(String)).new { |hash, name| hash[name] = [] of String }
      scan_processing(queue).each { |key| owner_queue(key, known).try { |name| keys[name] << key } }
      wanted.flat_map do |name|
        (keys[name]?.try(&.sort) || [] of String).push(Resources::SdkGateway::PROCESSING_PREFIX + name).map { |key| {key, name} }
      end
    end

    # Every key under `joobq:processing:` (`:<queue>` and what follows, when a queue is given).
    private def scan_processing(queue : String?) : Array(String)
      pattern = queue ? "#{PROCESSING}:#{queue.gsub(/[*?\[\]\\]/) { |c| "\\#{c}" }}*" : "#{PROCESSING}:*"
      keys = [] of String
      cursor = 0_i64
      loop do
        reply = @redis.scan(cursor, match: pattern, count: 500)
        cursor = reply[0].as(String).to_i64
        reply[1].as(Array).each { |key| keys << key.as(String) }
        break if cursor == 0
      end
      keys
    end

    # The longest known queue name that is the key's whole name after `joobq:processing:` or starts it before a `:`.
    private def owner_queue(key : String, known : Set(String)) : String?
      rest = key.lchop("#{PROCESSING}:")
      return rest if known.includes?(rest)

      position = rest.size - 1
      while position > 0 && (index = rest.rindex(':', position))
        candidate = rest[0, index]
        return candidate if known.includes?(candidate)
        position = index - 1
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

    # The job with this jid, searching every queue's processing list (short), then the delayed and dead sets, then
    # the waiting lists. Each place may use `PLACE_CAP` entries and all together `SEARCH_CAP`. The flag is false when
    # a place was not read to its end.
    def find(jid : String) : {Found?, Bool}
      names = @catalog.names
      places = processing_places(nil).map { |key, name| Place.new(JobState::Processing, key, "list", name) }
      places << Place.new(JobState::Delayed, DELAYED, "zset", nil)
      places << Place.new(JobState::Dead, DEAD, "zrev", nil)
      names.each { |name| places << Place.new(JobState::Waiting, name, "list", name) }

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
               in .processing?          then processing_places(queue).map { |key, name| Place.new(state, key, "list", name) }
               in .delayed?, .retrying? then [Place.new(state, DELAYED, "zset", nil)]
               in .dead?                then [Place.new(state, DEAD, "zrev", nil)]
               end
      locate(places, jids)
    end

    private def locate(places : Array(Place), jids : Array(String)) : {Array(Found), Bool}
      missing = jids.to_set
      found = [] of Found
      budget = SEARCH_CAP
      complete = true
      share = places.size == 1 ? SEARCH_CAP : PLACE_CAP # a search of one place has all of the budget

      places.each do |place|
        break if missing.empty?
        (complete = false; break) if budget <= 0

        used, whole, members = scan(place, missing.dup, Math.min(budget, share))
        budget -= used
        complete = false unless whole
        members.each do |member|
          entry = found_in(place, member) || next
          next unless missing.delete(entry.jid)

          found << entry
        end
      end
      {found, complete}
    end

    # Reads `place` in calls of `SCAN_CALL` entries until its end, `budget` entries, or every wanted jid is found.
    private def scan(place : Place, wanted : Set(String), budget : Int32) : {Int32, Bool, Array(String)}
      used = 0
      matches = [] of String
      while used < budget
        count = Math.min(SCAN_CALL, budget - used)
        reply = run(SCAN, SCAN_SHA, [place.key], [place.kind, used.to_s, count.to_s] + wanted.to_a).as(Array)
        used += reply[0].as(Int64).to_i
        reply[2].as(Array).each do |member|
          matches << member.to_s
          jid = member.to_s[/"jid":"([^"]*)"/, 1]?
          wanted.delete(jid) if jid
        end
        return {used, true, matches} if reply[1].as(Int64) == 1 || wanted.empty?
      end
      {used, false, matches}
    end

    # EVALSHA, which sends the script's hash instead of its text; the first call after Redis forgot it sends the text.
    private def run(script : String, sha : String, keys : Array(String), args : Array(String))
      @redis.evalsha(sha, keys, args)
    rescue ex : ::Redis::Error
      raise ex unless ex.message.to_s.starts_with?("NOSCRIPT")

      @redis.eval(script, keys, args)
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

      jids = jids.uniq
      found, complete = locate_in(state, queue, jids)
      act(jids, found, complete) { |entry, tally, known| retry_found(entry, tally, known) }
    end

    # The same for a job already found.
    def retry(found : Found) : Views::JobOutcome
      return Views::JobOutcome.from(@dead.redrive([found.jid])) if found.state.dead?

      act([found.jid], [found], true) { |entry, tally, known| retry_found(entry, tally, known) }
    end

    # A processing job is held by a worker, which would put it back when it finishes: it is not deleted from here.
    def delete(state : JobState, queue : String?, jids : Array(String)) : Views::JobOutcome
      return Views::JobOutcome.from(@dead.purge(jids)) if state.dead?
      return Views::JobOutcome.new(0, [] of String, jids.uniq, [] of String, [] of String) if state.processing?

      jids = jids.uniq
      found, complete = locate_in(state, queue, jids)
      act(jids, found, complete) { |entry, tally, _| delete_found(entry, tally) }
    end

    def delete(found : Found) : Views::JobOutcome
      return Views::JobOutcome.from(@dead.purge([found.jid])) if found.state.dead?
      return Views::JobOutcome.new(0, [] of String, [found.jid], [] of String, [] of String) if found.state.processing?

      act([found.jid], [found], true) { |entry, tally, _| delete_found(entry, tally) }
    end

    private class Tally
      property succeeded = 0
      getter unsupported = [] of String
      getter conflicted = [] of String
    end

    # Jids not found are `missing` when the whole place was read, and `unsearched` when the search stopped at its cap:
    # a job beyond the cap may well exist.
    private def act(jids : Array(String), found : Array(Found), complete : Bool, & : Found, Tally, Set(String) ->) : Views::JobOutcome
      tally = Tally.new
      known = @catalog.names.to_set
      found.each { |entry| yield entry, tally, known }
      absent = jids - found.map(&.jid)
      Views::JobOutcome.new(tally.succeeded, complete ? absent : [] of String, tally.unsupported, tally.conflicted, complete ? [] of String : absent)
    end

    # Both act on where the job was actually found (`found.state`), whatever state the caller named.
    private def retry_found(found : Found, tally : Tally, known : Set(String)) : Nil
      if found.state.scheduled?
        run_now(found, tally, known)
      else
        tally.unsupported << found.jid
      end
    end

    private def delete_found(found : Found, tally : Tally) : Nil
      # never a processing job: `delete` refuses those before it gets here
      removed = found.state.scheduled? ? @redis.zrem(DELAYED, found.member) : @redis.lrem(found.queue, 1, found.member)
      removed == 1 ? (tally.succeeded += 1) : tally.conflicted << found.jid
    end

    private def run_now(found : Found, tally : Tally, known : Set(String)) : Nil
      # The queue is read from the stored job: only a queue the catalog knows may be pushed to.
      return tally.unsupported << found.jid unless known.includes?(found.queue)

      fields = found.job.as_h.dup
      fields["status"] = JSON::Any.new("Enqueued") # as the store's own scheduler does when a delayed job falls due
      case run(RUN_NOW, RUN_NOW_SHA, [DELAYED, found.queue, "#{RETRY_LOCK}:#{found.jid}"], [found.member, JSON::Any.new(fields).to_json])
      when  1 then tally.succeeded += 1
      when -1 then tally.unsupported << found.jid # its queue name is not a queue
      else         tally.conflicted << found.jid
      end
    end
  end
end
