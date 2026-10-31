module JoobQUI::Api::Resources
  # The workflow names that can be started: those this server or any worker has registered, for the console's list of
  # registered workflows and the Start dialog. There can be thousands, so the answer is a page of the matches for `q`.
  #
  # The engine has no call that lists them, only a `latest` pointer per name (what `Store#latest_definition` reads), so
  # this scans for those pointers. A scan reads the whole key space, so the sorted list is kept for a few seconds and
  # every page and search is cut from it: a cursor is an offset into that list, and a name registered between two pages
  # can shift the next one by a row.
  class WorkflowDefinitions
    CACHE_FOR     = 15.seconds
    SCAN_COUNT    =   1000
    MAX_NAMES     = 20_000
    DEFAULT_LIMIT =     50
    MAX_LIMIT     =    200
    MAX_QUERY     =    100

    # The names in order, the same names lower-cased for matching, and whether the scan stopped at MAX_NAMES.
    record Listing, names : Array(String), lower : Array(String), truncated : Bool

    def initialize(store : JoobQPro::Workflows::Store, redis : ::Redis::PooledClient, cache_for : Time::Span = CACHE_FOR)
      @listing = Metrics::Memo(Listing).new(cache_for) { WorkflowDefinitions.scan(store, redis) }
    end

    def routes(router : Router) : Nil
      router.get("/workflow-definitions", summary: "Search the workflow names that can be started", returns: OpenApi.of(Views::WorkflowDefinitionPage),
        description: "Names registered by this server or a worker, in order, once each whatever their versions; `total` counts the matches. Kept for #{CACHE_FOR.total_seconds.to_i} seconds.",
        query: {"q" => "Part of the name, in any case", "cursor" => "From the previous page's next_cursor", "limit" => "Page size (#{DEFAULT_LIMIT}, at most #{MAX_LIMIT})"}) do |req|
        Response.ok(page(req.text("q"), req.int("limit", DEFAULT_LIMIT, MAX_LIMIT), req.text("cursor")))
      end
    end

    def page(query : String?, limit : Int32 = DEFAULT_LIMIT, cursor : String? = nil) : Views::WorkflowDefinitionPage
      listing = @listing.call
      names = matching(listing, query)
      offset = Cursor.decode(cursor)
      rows = names[offset, limit + 1]? || [] of String
      more = rows.size > limit
      Views::WorkflowDefinitionPage.new(rows.first(limit).map { |name| Views::WorkflowDefinitionName.new(name) }, more ? Cursor.encode(offset + limit) : nil, names.size, listing.truncated)
    end

    # Every registered name, in order.
    def names : Array(String)
      @listing.call.names
    end

    private def matching(listing : Listing, query : String?) : Array(String)
      needle = query ? Api.clean(query, MAX_QUERY).downcase.strip : ""
      return listing.names if needle.empty?

      found = [] of String
      listing.lower.each_with_index { |name, index| found << listing.names[index] if name.includes?(needle) }
      found
    end

    # `joobq_pro:wf:def:<name>:latest` for every published definition (the other `def` keys end in a hash).
    def self.scan(store : JoobQPro::Workflows::Store, redis : ::Redis::PooledClient) : Listing
      prefix = store.key("def", "")
      found = Set(String).new
      cursor = "0"
      loop do
        reply = redis.scan(cursor, match: store.key("def", "*", "latest"), count: SCAN_COUNT)
        cursor = reply[0].to_s
        reply[1].as(Array(::Redis::RedisValue)).each do |key|
          name = key.to_s.lchop(prefix).rchop(":latest")
          found << name unless name.empty?
        end
        break if cursor == "0"
      end
      sorted = found.to_a.sort
      names = sorted.first(MAX_NAMES)
      Listing.new(names, names.map(&.downcase), sorted.size > MAX_NAMES)
    end
  end
end
