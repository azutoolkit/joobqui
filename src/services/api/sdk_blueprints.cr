module JoobQUI::Api
  # The blueprints of code-first SDK workflows, which their workers send when they start (`POST /api/v1/sdk/blueprints`).
  #
  # A blueprint is the workflow's structure as data: its nodes (steps, waits, timers, parallel and sequence groups), the
  # references each step's input makes, its retry and compensation, and its queries. It is normalized (only known fields
  # are kept, so a literal input never reaches Redis), and versioned by the SHA-256 of that normal form.
  #
  # Each new version gets an engine stand-in definition of its own (the one signal step the engine waits on, plus the
  # blueprint's queries), so a run is pinned to the version it started on by the engine's own `def_hash`, queries are
  # answered by the engine (`Client#query`, from the run's input and checkpoints), and the console shows the run with the
  # blueprint's real structure (`#display`). Registering a known version does nothing; a new one is kept beside the old.
  class SdkBlueprints
    # name => {blueprint hash => Record}
    PREFIX = "joobqui:sdk:blueprints:"
    # name => {engine definition hash => blueprint hash}: which blueprint a run's `def_hash` stands for.
    BY_DEF = "joobqui:sdk:blueprint_defs:"

    KINDS            = %w[step wait_for timer child parallel sequence scope]
    LEAVES           = %w[step wait_for timer child]
    RESERVED_QUERIES = %w[state steps]
    REFERENCE        = /\A\$\{(input|steps|signals|updates)(?:\.([\w\-:\[\]]+))?(?:\.[\w\-:\[\]]+)*\}\z/
    # What an update handler's validate, input and result may read: the run's context plus `${update...}` (the update
    # being handled: `update.input`, `update.name`, `update.id`).
    UPDATE_REFERENCE  = /\A\$\{(input|steps|signals|updates|update)(?:\.([\w\-:\[\]]+))?(?:\.[\w\-:\[\]]+)*\}\z/
    NAME              = /\A[\w\-.:]{1,200}\z/
    MAX_NODES         =        500
    MAX_DEPTH         =          8
    MAX_QUERIES       =        100
    MAX_REFERENCES    =         64
    MAX_AFTER         =         64
    MAX_TEMPLATE_KEYS =        100
    MAX_NON_RETRYABLE =         50
    MAX_CHANGES       =         50
    MAX_UPDATES       =         50
    MAX_BYTES         =    262_144
    MAX_VERSIONS      =         50
    CLAIM_STALE_MS    = 30_000_i64
    CACHE_SIZE        =      1_000

    record Record, blueprint_hash : String, name : String, sdk_language : String, registered_at : Int64,
      def_hash : String?, blueprint : JSON::Any do
      include JSON::Serializable
    end

    # How the stand-in definition of a new version is made (the gateway's: it knows what a stand-in is), from the
    # workflow's name, the version's queries and its blueprint hash (which makes each version's definition hash its own).
    # Builds the engine definition a new blueprint version is published as: `(name, queries, blueprint hash, normalized
    # blueprint)`. The gateway passes the compiled definition (`SdkBlueprints.compile`) when the engine conducts SDK
    # runs, else the stand-in of the SDK-conducted model.
    alias StandIn = Proc(String, Hash(String, String), String, JSON::Any, JoobQPro::Workflows::Definition)

    def initialize(@redis : ::Redis::PooledClient)
      @cache = {} of String => JoobQPro::Workflows::Definition?
      @lock = Sync::Mutex.new
    end

    # Registers a version; `{record, created}`. The stand-in is built (not yet published) by `stand_in`, its hash written
    # here, and only then published by `publish`, so no run can be pinned to a definition this map does not know.
    def register(name : String, sdk_language : String, raw : JSON::Any, stand_in : StandIn,
                 publish : Proc(JoobQPro::Workflows::Definition, Nil), now : Int64 = Time.utc.to_unix_ms,
                 engine : Bool = true) : {Record, Bool}
      raise Invalid.new("name is not a workflow name (letters, digits, _ - . :)") unless NAME.matches?(name)
      normal = normalize(name, raw)
      refuse_engine_only!(normal) unless engine
      text = canonical(normal)
      raise Invalid.new("blueprint is larger than #{MAX_BYTES} bytes") if text.bytesize > MAX_BYTES
      hash = Digest::SHA256.hexdigest(text)[0, 16]
      key = PREFIX + name

      if known = @redis.hget(key, hash).try { |json| Record.from_json(json) }
        return {known, false} if known.def_hash || now - known.registered_at < CLAIM_STALE_MS
      end
      claim = Record.new(hash, name, Api.clean(sdk_language.downcase, 32), now, nil, normal)
      unless known || @redis.hsetnx(key, hash, claim.to_json) == 1
        return {Record.from_json(@redis.hget(key, hash).not_nil!), false} # another worker registers it now
      end

      queries = normal["queries"].as_h.transform_values(&.as_s)
      begin
        definition = stand_in.call(name, queries, hash, normal)
        done = Record.new(hash, name, claim.sdk_language, now, definition.hash_id, normal)
        @redis.pipelined do |pipe|
          pipe.hset(BY_DEF + name, definition.hash_id, hash)
          pipe.hset(key, hash, done.to_json)
        end
        publish.call(definition)
      rescue ex
        # A blueprint the engine refused (or a failed publish) must not stay claimed: a retry would be told it is known.
        @redis.hdel(key, hash) unless known
        raise ex
      end
      prune(name, hash)
      {done, true}
    end

    # The structure a run shows in the console: a definition built from its blueprint (never registered or run), or nil
    # for a run that has none (a Crystal workflow, or an SDK run started before its worker registered a blueprint).
    def display(state : JoobQPro::Workflows::State) : JoobQPro::Workflows::Definition?
      cache_key = "#{state.name}:#{state.def_hash}"
      @lock.synchronize { return @cache[cache_key] if @cache.has_key?(cache_key) }
      found = lookup(state.name, state.def_hash)
      @lock.synchronize do
        @cache.clear if @cache.size >= CACHE_SIZE
        @cache[cache_key] = found # a def_hash names one blueprint for good: safe to keep
      end
      found
    end

    # True when `def_hash` is a definition published for one of `name`'s blueprints (compiled or stand-in): the
    # workflow belongs to an SDK, not to a Crystal worker.
    def owns?(name : String, def_hash : String) : Bool
      !@redis.hget(BY_DEF + name, def_hash).nil?
    end

    def find(name : String, hash : String) : Record?
      @redis.hget(PREFIX + name, hash).try { |json| Record.from_json(json) }
    end

    # The `task_queue` a run of workflow `name` pinned to the engine definition `def_hash` should be orchestrated on,
    # read from the blueprint that definition stands for; nil when there is no blueprint (a legacy or Crystal run).
    def task_queue(name : String, def_hash : String) : String?
      hash = @redis.hget(BY_DEF + name, def_hash) || return
      record = find(name, hash) || return
      record.blueprint["task_queue"]?.try(&.as_s?)
    rescue JSON::ParseException | KeyError | TypeCastError
      nil
    end

    private def lookup(name : String, def_hash : String) : JoobQPro::Workflows::Definition?
      hash = @redis.hget(BY_DEF + name, def_hash) || return
      record = find(name, hash) || return
      SdkBlueprints.definition(record.blueprint)
    rescue JSON::ParseException | KeyError | TypeCastError
      nil
    end

    # Steps for the console: the leaves of the blueprint, each depending on the leaves that run before it (a parallel
    # group's branches all start after what precedes the group, and what follows waits for every branch).
    def self.definition(blueprint : JSON::Any) : JoobQPro::Workflows::Definition
      steps = [] of JoobQPro::Workflows::Step
      place_all(blueprint["nodes"].as_a, [] of String, steps)
      queries = blueprint["queries"].as_h.transform_values(&.as_s)
      JoobQPro::Workflows::Definition.new(blueprint["name"].as_s, steps, version: blueprint["version"].as_i, queries: queries,
        changes: changes(blueprint), scopes: scopes(blueprint["nodes"].as_a))
    end

    # The definition the engine conducts a blueprint's runs with (`Definition#task_queue`): the same steps and
    # dependencies as `definition`, with the blueprint's retry policies and timeout, and its activities sent to the
    # blueprint's task queue for the SDK workers there. Each step's activity is `<workflow>/<step>` (its compensation
    # `<workflow>/<step>/compensate`) and gets the run's input: the SDK resolves the step's own references against it
    # and the outputs the lease carries, as it always has.
    def self.compile(blueprint : JSON::Any, version : Int32, blueprint_hash : String) : JoobQPro::Workflows::Definition
      name = blueprint["name"].as_s
      steps = [] of JoobQPro::Workflows::Step
      place_all(blueprint["nodes"].as_a, [] of String, steps, name)
      queries = blueprint["queries"].as_h.transform_values(&.as_s)
      # The blueprint's hash rides in the definition (an inert change: no step is gated on it), so two blueprints
      # that compile to the same steps, registered at once, still get definitions of their own.
      changes = changes(blueprint) << JoobQPro::Workflows::Change.new("blueprint-#{blueprint_hash}")
      continuation = blueprint["continue_as_new"]?.try do |policy|
        JoobQPro::Workflows::ContinuePolicy.new(policy["input"]? || ENGINE_INPUT, policy["only_if"]?.try(&.as_s?),
          policy["max_events"]?.try(&.as_i?), policy["max_runs"]?.try(&.as_i?))
      end
      JoobQPro::Workflows::Definition.new(name, steps, version: version, queries: queries, changes: changes,
        timeout_ms: blueprint["timeout_ms"]?.try(&.as_i64?), task_queue: blueprint["task_queue"]?.try(&.as_s?) || "workflows",
        continue_as_new: continuation, scopes: scopes(blueprint["nodes"].as_a), updates: updates(blueprint, name)).validate!
    rescue ex : JoobQPro::Workflows::DefinitionError
      raise Invalid.new("blueprint cannot run on the workflow engine: #{ex.message}")
    end

    # The activity the engine sends for a step (and its compensation) of an SDK workflow.
    def self.activity_name(workflow : String, step : String, compensate : Bool = false) : String
      compensate ? "#{workflow}/#{step}/compensate" : "#{workflow}/#{step}"
    end

    # The activity of an update handler: `@` is not allowed in a step name, so it never meets a step's activity.
    def self.update_activity(workflow : String, update : String) : String
      "#{workflow}/@update/#{update}"
    end

    # The blueprint's changes (versioning): what its steps' gates refer to.
    private def self.changes(blueprint : JSON::Any) : Array(JoobQPro::Workflows::Change)
      (blueprint["changes"]?.try(&.as_a?) || [] of JSON::Any).map do |change|
        JoobQPro::Workflows::Change.new(change["id"].as_s, change["min"].as_i, change["max"].as_i)
      end
    end

    # The cancellation scopes: every `scope` group of the blueprint, in the order they appear.
    def self.scopes(nodes : Array(JSON::Any), into = [] of JoobQPro::Workflows::Scope) : Array(JoobQPro::Workflows::Scope)
      nodes.each do |node|
        if node["kind"].as_s == "scope"
          into << JoobQPro::Workflows::Scope.new(node["name"].as_s, node["timeout_ms"]?.try(&.as_i64?), node["non_cancellable"]?.try(&.as_bool?) || false)
        end
        node["children"]?.try { |children| scopes(children.as_a, into) }
      end
      into
    end

    # The update handlers: with `handler` the SDK's handler runs as the activity `<workflow>/@update/<name>` and its
    # output is the update's result; without one the update only records `result` (resolved by the engine).
    private def self.updates(blueprint : JSON::Any, workflow : String) : Hash(String, JoobQPro::Workflows::UpdateHandler)
      found = {} of String => JoobQPro::Workflows::UpdateHandler
      blueprint["updates"]?.try(&.as_h?).try &.each do |name, spec|
        found[name] = JoobQPro::Workflows::UpdateHandler.new(spec["validate"]?.try(&.as_s?), nil, spec["message"]?.try(&.as_s?),
          spec["handler"]?.try(&.as_bool?) ? update_activity(workflow, name) : nil,
          spec["input"]? || UPDATE_INPUT, spec["result"]? || UPDATE_INPUT, spec["timeout_ms"]?.try(&.as_i64?) || 30_000_i64)
      end
      found
    end

    UPDATE_INPUT = JSON::Any.new("${update.input}")

    ENGINE_INPUT = JSON::Any.new("${input}")
    # How long one attempt of an SDK step may run. A worker that dies is noticed sooner, by its lease; this only ends an
    # attempt whose worker is alive but never answers (the engine's own default, 10 minutes, would cut long steps).
    STEP_TIMEOUT_MS = 86_400_000_i64

    protected def self.place_all(nodes : Array(JSON::Any), before : Array(String), steps : Array(JoobQPro::Workflows::Step),
                                 engine : String? = nil, scope : String? = nil) : Array(String)
      nodes.reduce(before) { |preds, node| place(node, preds, steps, engine, scope) }
    end

    # `engine`: the workflow's name when placing for `compile` (real activities and policies), nil for the console view.
    private def self.place(node : JSON::Any, before : Array(String), steps : Array(JoobQPro::Workflows::Step),
                           engine : String? = nil, scope : String? = nil) : Array(String)
      name = node["name"].as_s
      if after = node["after"]?.try(&.as_a?) # the engine DSL's `after:`: on top of what precedes the node
        before = (before + after.map(&.as_s)).uniq
      end
      case node["kind"].as_s
      when "sequence" then place_all(node["children"].as_a, before, steps, engine, scope)
      when "scope"    then place_all(node["children"].as_a, before, steps, engine, name) # its steps, in sequence
      when "parallel"
        ends = node["children"].as_a.flat_map { |child| place(child, before, steps, engine, scope) }
        ends.empty? ? before : ends
      when "wait_for"
        steps << JoobQPro::Workflows::Step.signal(name, node["signal"].as_s, before.dup, timeout_ms: node["timeout_ms"]?.try(&.as_i64?),
          condition: condition(node), compensate: compensation(node, name, engine), gate: gate(node), scope: scope)
        [name]
      when "timer"
        steps << JoobQPro::Workflows::Step.timer(name, node["for_ms"].as_i64, before.dup,
          condition: condition(node), compensate: compensation(node, name, engine), gate: gate(node), scope: scope)
        [name]
      when "child"
        steps << JoobQPro::Workflows::Step.child(name, node["workflow"].as_s, before.dup, input: node["input"]? || ENGINE_INPUT,
          condition: condition(node), compensate: compensation(node, name, engine), gate: gate(node), scope: scope)
        [name]
      else
        return place_step(node, name, before, steps, engine, scope) if engine

        steps << JoobQPro::Workflows::Step.activity(name, node["activity"]?.try(&.as_s?) || name, before.dup,
          retry: display_retry(node), compensate: compensation(node, name, engine), condition: condition(node),
          gate: gate(node), scope: scope)
        [name]
      end
    end

    private def self.condition(node : JSON::Any) : String?
      node["only_if"]?.try(&.as_s?)
    end

    # Which runs take the leaf, by their version of a change (open ended where min or max is absent).
    private def self.gate(node : JSON::Any) : JoobQPro::Workflows::VersionGate?
      spec = node["gate"]?.try(&.as_h?) || return
      JoobQPro::Workflows::VersionGate.new(spec["change"].as_s, spec["min"]?.try(&.as_i?), spec["max"]?.try(&.as_i?))
    end

    # A leaf's compensation: for the engine the SDK activity `<workflow>/<step>/compensate` with the run's input (the SDK
    # resolves the compensation's references); for the console the activity the blueprint names.
    private def self.compensation(node : JSON::Any, name : String, engine : String?) : JoobQPro::Workflows::Compensation?
      comp = node["compensate"]?.try(&.as_h?) || return
      return JoobQPro::Workflows::Compensation.new(activity_name(engine, name, compensate: true), ENGINE_INPUT) if engine
      JoobQPro::Workflows::Compensation.new(comp["activity"]?.try(&.as_s?) || "#{JoobQPro::Workflows::State::COMPENSATION_PREFIX}#{name}")
    end

    private def self.display_retry(node : JSON::Any) : JoobQPro::Workflows::RetryPolicy
      JoobQPro::Workflows::RetryPolicy.new(max_attempts: node["retry"]?.try(&.["attempts"]?).try(&.as_i?) || 1)
    end

    private def self.retry_policy(node : JSON::Any) : JoobQPro::Workflows::RetryPolicy
      policy = node["retry"]?.try(&.as_h?)
      JoobQPro::Workflows::RetryPolicy.new(
        max_attempts: policy.try(&.["attempts"]?).try(&.as_i?) || 1,
        initial_ms: policy.try(&.["initial_ms"]?).try(&.as_i64?) || 1000_i64,
        backoff: policy.try(&.["backoff"]?).try { |b| b.as_f? || b.as_i?.try(&.to_f) } || 2.0,
        max_ms: policy.try(&.["maximum_ms"]?).try(&.as_i64?) || 30_000_i64,
        non_retryable: policy.try(&.["non_retryable"]?).try(&.as_a?).try(&.map(&.as_s)) || [] of String)
    end

    private def self.place_step(node : JSON::Any, name : String, before : Array(String),
                                steps : Array(JoobQPro::Workflows::Step), workflow : String, scope : String?) : Array(String)
      steps << JoobQPro::Workflows::Step.activity(name, activity_name(workflow, name), before.dup,
        input: ENGINE_INPUT, retry: retry_policy(node), compensate: compensation(node, name, workflow), condition: condition(node),
        timeout_ms: node["timeout_ms"]?.try(&.as_i64?) || STEP_TIMEOUT_MS,
        heartbeat_ms: node["heartbeat_ms"]?.try(&.as_i64?),
        schedule_to_start_ms: node["schedule_to_start_ms"]?.try(&.as_i64?), gate: gate(node), scope: scope)
      [name]
    end

    # Keeps the newest MAX_VERSIONS versions of a workflow (and always the one just registered). A run of a dropped
    # version still answers its queries (they live in its engine definition) and shows its steps as recorded.
    private def prune(name : String, keep : String) : Nil
      all = @redis.hgetall(PREFIX + name)
      return if all.size <= MAX_VERSIONS

      records = all.values.compact_map { |json| Record.from_json(json) rescue nil }
      stale = records.reject { |r| r.blueprint_hash == keep }.sort_by!(&.registered_at).first(all.size - MAX_VERSIONS)
      return if stale.empty?

      stale.each do |record|
        @redis.hdel(PREFIX + name, record.blueprint_hash)
        record.def_hash.try { |def_hash| @redis.hdel(BY_DEF + name, def_hash) }
      end
    end

    # ---- normal form ----------------------------------------------------------------------------------------------

    private def normalize(name : String, raw : JSON::Any) : JSON::Any
      body = raw.as_h? || raise Invalid.new("blueprint must be an object")
      nodes = body["nodes"]?.try(&.as_a?) || raise Invalid.new("blueprint.nodes must be a list")
      raise Invalid.new("blueprint.nodes must not be empty") if nodes.empty?
      seen = Set(String).new
      normal_nodes = nodes.map { |node| normal_node(node, 1, seen, false) }
      raise Invalid.new("blueprint has more than #{MAX_NODES} nodes") if seen.size > MAX_NODES
      leaves = Set(String).new
      collect_leaves(normal_nodes, leaves)
      normal_nodes.each { |node| check_references(node, leaves) }
      normal_nodes.each { |node| check_after(node, leaves) }
      check_acyclic!(normal_nodes)

      queries = body["queries"]?.try { |q| q.as_h? || raise Invalid.new("blueprint.queries must be an object") } || {} of String => JSON::Any
      raise Invalid.new("blueprint has more than #{MAX_QUERIES} queries") if queries.size > MAX_QUERIES
      normal_queries = {} of String => JSON::Any
      queries.each do |query, expr|
        raise Invalid.new("query name #{Api.clean(query, 64).inspect} is not valid (letters, digits, _ and -)") unless JoobQPro::Workflows::Definition.valid_id?(query) && query.size <= 100
        raise Invalid.new("query name #{query.inspect} is reserved") if RESERVED_QUERIES.includes?(query)
        text = expr.as_s? || raise Invalid.new("query #{query} must be a reference string")
        check_reference(text, leaves, "query #{query}")
        normal_queries[query] = JSON::Any.new(text)
      end

      version = body["version"]?.try(&.as_i?) || 1
      raise Invalid.new("blueprint.version must be between 1 and 1000000") unless 1 <= version <= 1_000_000
      normal = {
        "name"       => JSON::Any.new(name),
        "version"    => JSON::Any.new(version.to_i64),
        "task_queue" => JSON::Any.new(Api.clean(body["task_queue"]?.try(&.as_s?) || "workflows", 128)),
        "queries"    => JSON::Any.new(normal_queries),
        "nodes"      => JSON::Any.new(normal_nodes),
      }
      # The workflow-level timeout (the whole run's deadline), kept so it survives normalization and is versioned by
      # the blueprint hash instead of being dropped; `compile` gives it to the engine (`Definition#timeout_ms`).
      if timeout = milliseconds(body["timeout_ms"]?, "timeout_ms")
        normal["timeout_ms"] = JSON::Any.new(timeout)
      end
      if continuation = body["continue_as_new"]?.try { |c| c.raw.nil? ? nil : c }
        normal["continue_as_new"] = normal_continue(continuation, leaves)
      end
      if changes = normal_changes(body["changes"]?)
        normal["changes"] = changes
      end
      check_gates(normal_nodes, normal["changes"]?)
      if updates = normal_updates(body["updates"]?, leaves)
        normal["updates"] = updates
      end
      object(normal)
    end

    private def normal_node(raw : JSON::Any, depth : Int32, seen : Set(String), in_scope : Bool) : JSON::Any
      raise Invalid.new("blueprint nests deeper than #{MAX_DEPTH} levels") if depth > MAX_DEPTH
      node = raw.as_h? || raise Invalid.new("every blueprint node must be an object")
      name = node["name"]?.try(&.as_s?) || raise Invalid.new("every blueprint node needs a name")
      kind = node["kind"]?.try(&.as_s?) || raise Invalid.new("node #{Api.clean(name, 64).inspect} needs a kind")
      raise Invalid.new("node #{Api.clean(name, 64).inspect} has an unknown kind #{Api.clean(kind, 32).inspect}") unless KINDS.includes?(kind)
      raise Invalid.new("node name #{Api.clean(name, 64).inspect} is not valid") unless NAME.matches?(name) && !name.starts_with?(JoobQPro::Workflows::State::COMPENSATION_PREFIX)
      raise Invalid.new("node name #{name.inspect} is reserved") if name == Resources::SdkGateway::POLYGLOT_STEP
      raise Invalid.new("duplicate node name #{name.inspect}") unless seen.add?(name)
      raise Invalid.new("blueprint has more than #{MAX_NODES} nodes") if seen.size > MAX_NODES

      fields = {"name" => JSON::Any.new(name), "kind" => JSON::Any.new(kind)}
      case kind
      when "parallel", "sequence", "scope"
        children = node["children"]?.try(&.as_a?) || raise Invalid.new("#{kind} #{name.inspect} needs children")
        if kind == "scope"
          raise Invalid.new("scope #{name.inspect} is inside another scope: scopes do not nest") if in_scope
          raise Invalid.new("scope name #{name.inspect} is not valid (letters, digits, _ and -)") unless JoobQPro::Workflows::Definition.valid_id?(name)
          normal_scope(node, name, fields)
        end
        raise Invalid.new("#{kind} #{name.inspect} needs children") if children.empty? && kind == "scope"
        fields["children"] = JSON::Any.new(children.map { |child| normal_node(child, depth + 1, seen, in_scope || kind == "scope") })
      when "wait_for"
        signal = node["signal"]?.try(&.as_s?).try(&.strip.presence) || raise Invalid.new("wait_for #{name.inspect} needs a signal")
        Resources::SdkGateway.refuse_reserved_signal!(signal)
        fields["signal"] = JSON::Any.new(Api.clean(signal, 200))
        fields["timeout_ms"] = JSON::Any.new(milliseconds(node["timeout_ms"]?, "#{name}.timeout_ms") || 600_000_i64)
      when "timer"
        fields["for_ms"] = JSON::Any.new(milliseconds(node["for_ms"]?, "#{name}.for_ms") || raise Invalid.new("timer #{name.inspect} needs for_ms"))
      when "child"
        workflow = node["workflow"]?.try(&.as_s?).try(&.strip.presence) || raise Invalid.new("child #{name.inspect} needs a workflow")
        raise Invalid.new("#{name}.workflow is not a workflow name") unless NAME.matches?(workflow)
        fields["workflow"] = JSON::Any.new(workflow)
        fields["input"] = node["input"]?.try { |raw| raw.raw.nil? ? nil : template(raw, "#{name}.input", 1) } || ENGINE_INPUT
        # The engine neither retries nor times out a child run: retries belong to the child's own steps, a deadline to
        # the child workflow's `timeout_ms`.
        {"retry", "timeout_ms"}.each do |field|
          next if node[field]?.nil? || node[field].raw.nil?
          raise Invalid.new("#{name}.#{field} is not supported on a child: give the child workflow's own steps a retry, or the child workflow a timeout_ms")
        end
      else
        STEP_LIMITS.each do |field, minimum|
          ms = milliseconds(node[field]?, "#{name}.#{field}") || next
          raise Invalid.new("#{name}.#{field} must be at least #{minimum}") if ms < minimum
          fields[field] = JSON::Any.new(ms)
        end
        node["activity"]?.try(&.as_s?).try(&.strip.presence).try { |activity| fields["activity"] = JSON::Any.new(Api.clean(activity, 200)) }
        fields["references"] = JSON::Any.new(references(node["references"]?, name))
        node["retry"]?.try(&.as_h?).try { |retry| fields["retry"] = normal_retry(retry, name) }
      end
      if LEAVES.includes?(kind)
        # Every leaf may be undone (a step, a wait, a timer or a child that completed), run conditionally and wait for
        # other steps; groups may not.
        node["compensate"]?.try(&.as_h?).try do |comp|
          normal = {"references" => JSON::Any.new(references(comp["references"]?, "#{name}.compensate"))}
          comp["activity"]?.try(&.as_s?).try(&.strip.presence).try { |activity| normal["activity"] = JSON::Any.new(Api.clean(activity, 200)) }
          fields["compensate"] = object(normal)
        end
        if condition = node["only_if"]?.try { |raw| raw.raw.nil? ? nil : raw }
          text = condition.as_s? || raise Invalid.new("#{name}.only_if must be a reference string")
          raise Invalid.new("#{name}.only_if is not a ${...} reference") unless REFERENCE.matches?(text)
          fields["only_if"] = JSON::Any.new(text)
        end
        if gate = normal_gate(node["gate"]?, name)
          fields["gate"] = gate
        end
      else
        {"after", "only_if", "compensate", "gate"}.each do |field|
          value = node[field]?
          next if value.nil? || value.raw.nil? || value.as_a?.try(&.empty?)
          raise Invalid.new("#{name}.#{field} is only for step, wait_for, timer and child nodes (put it on the group's steps)")
        end
      end
      if after = normal_after(node["after"]?, name)
        fields["after"] = after
      end
      object(fields)
    end

    # The input of a child workflow or of a continued run, which the engine resolves (no SDK code runs for it): a
    # `${...}` reference, or objects and lists of them. Literal values are refused, as everywhere in a blueprint (they
    # stay in the worker's code; compute a constant in a step and refer to its output).
    private def template(raw : JSON::Any, where : String, depth : Int32, pattern : Regex = REFERENCE) : JSON::Any
      raise Invalid.new("#{where} nests deeper than #{MAX_DEPTH} levels") if depth > MAX_DEPTH
      if text = raw.as_s?
        raise Invalid.new("#{where}: #{Api.clean(text, 120).inspect} is not a ${...} reference (literal values are not sent)") unless pattern.matches?(text)
        raw
      elsif hash = raw.as_h?
        raise Invalid.new("#{where} has more than #{MAX_TEMPLATE_KEYS} keys") if hash.size > MAX_TEMPLATE_KEYS
        object(hash.to_h do |key, value|
          raise Invalid.new("#{where} has a key that is not a name") unless NAME.matches?(key)
          {key, template(value, "#{where}.#{key}", depth + 1, pattern)}
        end)
      elsif list = raw.as_a?
        raise Invalid.new("#{where} has more than #{MAX_TEMPLATE_KEYS} items") if list.size > MAX_TEMPLATE_KEYS
        JSON::Any.new(list.map_with_index { |value, i| template(value, "#{where}[#{i}]", depth + 1, pattern) })
      else
        raise Invalid.new("#{where} must be a ${...} reference, or an object or list of them (literal values are not sent)")
      end
    end

    # The references a template makes (each checked like a step's references).
    private def template_references(node : JSON::Any, into : Array(String)) : Nil
      if text = node.as_s?
        into << text
      else
        node.as_h?.try(&.each_value { |value| template_references(value, into) })
        node.as_a?.try(&.each { |value| template_references(value, into) })
      end
    end

    # The blueprint's `continue_as_new`: when the run ends (and `only_if` holds), it closes `continued_as_new` and a
    # fresh run starts with `input` (by default the same input), at most `max_runs` runs in the chain.
    private def normal_continue(raw : JSON::Any, leaves : Set(String)) : JSON::Any
      policy = raw.as_h? || raise Invalid.new("continue_as_new must be an object")
      fields = {"input" => policy["input"]?.try { |input| input.raw.nil? ? nil : template(input, "continue_as_new.input", 1) } || ENGINE_INPUT}
      refs = [] of String
      template_references(fields["input"], refs)
      if condition = policy["only_if"]?.try { |c| c.raw.nil? ? nil : c }
        text = condition.as_s? || raise Invalid.new("continue_as_new.only_if must be a reference string")
        refs << text
        fields["only_if"] = JSON::Any.new(text)
      end
      refs.each { |ref| check_reference(ref, leaves, "continue_as_new") }
      if !(policy["max_events"]?.try(&.raw).nil?) && refs.any?(&.starts_with?("${steps."))
        # max_events continues a run in the middle, when later steps have not run: their outputs would be null
        raise Invalid.new("continue_as_new cannot refer to steps when max_events is set (the run may continue before they run): use ${input...}")
      end
      {"max_runs" => 1..1_000_000, "max_events" => 10..10_000_000}.each do |field, range|
        value = policy[field]?.try { |v| v.raw.nil? ? nil : (v.as_i64? || raise Invalid.new("continue_as_new.#{field} must be a whole number")) } || next
        raise Invalid.new("continue_as_new.#{field} must be between #{range.begin} and #{range.end}") unless range.includes?(value)
        fields[field] = JSON::Any.new(value.to_i64)
      end
      object(fields)
    end

    # A cancellation scope: `timeout_ms` (from its first step's start; then it is cancelled as an operator would) or
    # `non_cancellable` (shielded cleanup that still runs when the workflow is cancelled, times out or fails), not both.
    private def normal_scope(node : Hash(String, JSON::Any), name : String, fields : Hash(String, JSON::Any)) : Nil
      timeout = milliseconds(node["timeout_ms"]?, "#{name}.timeout_ms")
      raise Invalid.new("#{name}.timeout_ms must be positive") if timeout && timeout <= 0
      flag = node["non_cancellable"]?
      shielded = false
      unless flag.nil? || flag.raw.nil?
        value = flag.as_bool?
        raise Invalid.new("#{name}.non_cancellable must be true or false") if value.nil?
        shielded = value
      end
      raise Invalid.new("scope #{name} is non_cancellable and cannot time out (bound its steps with timeout_ms)") if shielded && timeout
      fields["timeout_ms"] = JSON::Any.new(timeout) if timeout
      fields["non_cancellable"] = JSON::Any.new(true) if shielded
    end

    # The changes the blueprint's gates refer to (versioning): `{id, min, max}`, min defaulting to 0 (the path before the
    # change existed) and max to 1. A new run takes `max`.
    private def normal_changes(raw : JSON::Any?) : JSON::Any?
      return if raw.nil? || raw.raw.nil?
      list = raw.as_a? || raise Invalid.new("blueprint.changes must be a list")
      raise Invalid.new("blueprint has more than #{MAX_CHANGES} changes") if list.size > MAX_CHANGES
      seen = Set(String).new
      changes = list.map do |item|
        change = item.as_h? || raise Invalid.new("every change must be an object")
        id = change["id"]?.try(&.as_s?) || raise Invalid.new("every change needs an id")
        raise Invalid.new("change id #{Api.clean(id, 64).inspect} is not valid (letters, digits, _ and -)") unless JoobQPro::Workflows::Definition.valid_id?(id) && id.size <= 100
        raise Invalid.new("change id #{id.inspect} is reserved") if id.starts_with?("blueprint-")
        raise Invalid.new("duplicate change id #{id.inspect}") unless seen.add?(id)
        min = version_number(change["min"]?, "change #{id}.min") || JoobQPro::Workflows::DEFAULT_VERSION
        max = version_number(change["max"]?, "change #{id}.max") || 1
        raise Invalid.new("change #{id} has min above max") if min > max
        object({"id" => JSON::Any.new(id), "min" => JSON::Any.new(min.to_i64), "max" => JSON::Any.new(max.to_i64)})
      end.sort_by!(&.["id"].as_s)
      changes.empty? ? nil : JSON::Any.new(changes)
    end

    # A leaf's gate: it runs only for runs whose version of `change` is within min..max (open ended when absent).
    private def normal_gate(raw : JSON::Any?, name : String) : JSON::Any?
      return if raw.nil? || raw.raw.nil?
      gate = raw.as_h? || raise Invalid.new("#{name}.gate must be an object")
      change = gate["change"]?.try(&.as_s?) || raise Invalid.new("#{name}.gate needs a change")
      fields = {"change" => JSON::Any.new(Api.clean(change, 100))}
      min = version_number(gate["min"]?, "#{name}.gate.min")
      max = version_number(gate["max"]?, "#{name}.gate.max")
      raise Invalid.new("#{name}.gate needs a min or a max") if min.nil? && max.nil?
      raise Invalid.new("#{name}.gate has min above max") if min && max && min > max
      fields["min"] = JSON::Any.new(min.to_i64) if min
      fields["max"] = JSON::Any.new(max.to_i64) if max
      object(fields)
    end

    private def version_number(value : JSON::Any?, field : String) : Int32?
      return if value.nil? || value.raw.nil?
      number = value.as_i64? || raise Invalid.new("#{field} must be a whole number")
      raise Invalid.new("#{field} must be between 0 and 1000000") unless 0 <= number <= 1_000_000
      number.to_i
    end

    private def check_gates(nodes : Array(JSON::Any), changes : JSON::Any?) : Nil
      known = (changes.try(&.as_a) || [] of JSON::Any).to_h { |c| {c["id"].as_s, {c["min"].as_i, c["max"].as_i}} }
      each_leaf(nodes) do |node|
        gate = node["gate"]? || next
        change = gate["change"].as_s
        name = node["name"].as_s
        low, high = known[change]? || raise Invalid.new("#{name}.gate refers to an unknown change #{Api.clean(change, 64).inspect} (declare it in changes)")
        # A run takes the change's `max` when it first reaches a gated node; only a run replayed past that point gets 0
        # (allowed when the change's `min` is 0). A gate that admits neither skips the node in every run.
        allows = ->(version : Int32) do
          gate["min"]?.try { |min| version < min.as_i } != true && gate["max"]?.try { |max| version > max.as_i } != true
        end
        unless allows.call(high) || (low == 0 && allows.call(0))
          raise Invalid.new("#{name}.gate can never match: change #{change} gives new runs version #{high}#{low == 0 ? " (0 only to a replayed run)" : ""}")
        end
      end
    end

    # Update handlers by name: `handler` (the SDK runs its handler, whose output is the result), `validate` (a reference
    # that must be truthy or the update is rejected, with `message`), `input`/`result` (templates over the run's context
    # and `${update...}`), `timeout_ms` (how long the handler may take).
    private def normal_updates(raw : JSON::Any?, leaves : Set(String)) : JSON::Any?
      return if raw.nil? || raw.raw.nil?
      table = raw.as_h? || raise Invalid.new("blueprint.updates must be an object")
      raise Invalid.new("blueprint has more than #{MAX_UPDATES} updates") if table.size > MAX_UPDATES
      return if table.empty?
      normal = {} of String => JSON::Any
      table.each do |name, spec_raw|
        raise Invalid.new("update name #{Api.clean(name, 64).inspect} is not valid (letters, digits, _ and -)") unless JoobQPro::Workflows::Definition.valid_id?(name) && name.size <= 100
        spec = spec_raw.as_h? || raise Invalid.new("update #{name} must be an object")
        fields = {} of String => JSON::Any
        refs = [] of String
        if handler = spec["handler"]?.try { |v| v.raw.nil? ? nil : v }
          flag = handler.as_bool?
          raise Invalid.new("update #{name}.handler must be true or false") if flag.nil?
          fields["handler"] = JSON::Any.new(true) if flag
        end
        if validate = spec["validate"]?.try { |v| v.raw.nil? ? nil : v }
          text = validate.as_s? || raise Invalid.new("update #{name}.validate must be a reference string")
          raise Invalid.new("update #{name}.validate is not a ${...} reference") unless UPDATE_REFERENCE.matches?(text)
          refs << text
          fields["validate"] = JSON::Any.new(text)
        end
        spec["message"]?.try(&.as_s?).try(&.strip.presence).try { |m| fields["message"] = JSON::Any.new(Api.clean(m, 300)) }
        {"input", "result"}.each do |field|
          value = spec[field]?.try { |v| v.raw.nil? ? nil : v } || next
          fields[field] = template(value, "update #{name}.#{field}", 1, UPDATE_REFERENCE)
          template_references(fields[field], refs)
        end
        if timeout = milliseconds(spec["timeout_ms"]?, "update #{name}.timeout_ms")
          raise Invalid.new("update #{name}.timeout_ms must be positive") unless timeout > 0
          fields["timeout_ms"] = JSON::Any.new(timeout)
        end
        if !fields["handler"]? && (fields["input"]? || fields["timeout_ms"]?)
          raise Invalid.new("update #{name}: input and timeout_ms are for a handler (set handler, or use result)")
        end
        raise Invalid.new("update #{name}: result is for an update without a handler (the handler's return value is the result)") if fields["handler"]? && fields["result"]?
        raise Invalid.new("update #{name}: message is the text of a failed validate (set validate)") if fields["message"]? && !fields["validate"]?
        refs.each do |ref|
          match = UPDATE_REFERENCE.match(ref).not_nil!
          case match[1]
          when "steps"
            step = match[2]? || raise Invalid.new("update #{name}: ${steps} must name a step")
            raise Invalid.new("update #{name} refers to an unknown step #{Api.clean(step, 64).inspect}") unless leaves.includes?(step)
          when "update"
            # the update being handled: its input, name and id (anything else would read null)
            raise Invalid.new("update #{name}: #{Api.clean(ref, 120).inspect} is not ${update.input...}, ${update.name} or ${update.id}") unless {"input", "name", "id"}.includes?(match[2]?)
          when "updates"
            other = match[2]? || raise Invalid.new("update #{name}: ${updates} must name an update")
            raise Invalid.new("update #{name} refers to an unknown update #{Api.clean(other, 64).inspect}") unless table.has_key?(other)
          end
        end
        normal[name] = object(fields)
      end
      object(normal)
    end

    # A step's own time limits, in milliseconds, with the smallest value each accepts: `timeout_ms` (one attempt; the
    # default is a day), `heartbeat_ms` (how often the handler must call `ctx.heartbeat()`; the gateway round trip needs
    # a second), `schedule_to_start_ms` (how long the step may wait for a worker to take it).
    STEP_LIMITS = {"timeout_ms" => 1_i64, "heartbeat_ms" => 1_000_i64, "schedule_to_start_ms" => 1_000_i64}

    # `after`: steps (leaves) this one also waits for, on top of what precedes it (as the engine DSL's `after:`).
    private def normal_after(raw : JSON::Any?, name : String) : JSON::Any?
      return if raw.nil? || raw.raw.nil?
      list = raw.as_a? || raise Invalid.new("#{name}.after must be a list of step names")
      raise Invalid.new("#{name}.after has more than #{MAX_AFTER} steps") if list.size > MAX_AFTER
      names = list.map do |item|
        text = item.as_s? || raise Invalid.new("#{name}.after must be a list of step names")
        raise Invalid.new("#{name}.after cannot name the step itself") if text == name
        text
      end.uniq.sort!
      names.empty? ? nil : JSON::Any.new(names.map { |n| JSON::Any.new(n) })
    end

    private def normal_retry(retry : Hash(String, JSON::Any), name : String) : JSON::Any
      attempts = retry["attempts"]?.try(&.as_i?) || 1
      raise Invalid.new("#{name}.retry.attempts must be between 1 and 100") unless 1 <= attempts <= 100
      backoff = retry["backoff"]?.try { |b| b.as_f? || b.as_i?.try(&.to_f) } || 2.0
      raise Invalid.new("#{name}.retry.backoff must be between 1 and 10") unless 1.0 <= backoff <= 10.0
      fields = {
        "attempts"   => JSON::Any.new(attempts.to_i64),
        "initial_ms" => JSON::Any.new(milliseconds(retry["initial_ms"]?, "#{name}.retry.initial_ms") || 1_000_i64),
        "backoff"    => JSON::Any.new(backoff),
        "maximum_ms" => JSON::Any.new(milliseconds(retry["maximum_ms"]?, "#{name}.retry.maximum_ms") || 30_000_i64),
      }
      if types = non_retryable(retry["non_retryable"]?, name)
        fields["non_retryable"] = types
      end
      object(fields)
    end

    # Error types (the `error_class` a worker reports) that end the step at once instead of being retried.
    private def non_retryable(raw : JSON::Any?, name : String) : JSON::Any?
      return if raw.nil? || raw.raw.nil?
      list = raw.as_a? || raise Invalid.new("#{name}.retry.non_retryable must be a list of error types")
      raise Invalid.new("#{name}.retry.non_retryable has more than #{MAX_NON_RETRYABLE} types") if list.size > MAX_NON_RETRYABLE
      types = list.map do |item|
        # cleaned as the type a failing worker reports is (`fail_task`), or it could never match
        text = item.as_s?.try { |t| Api.clean(t, 200).strip.presence } || raise Invalid.new("#{name}.retry.non_retryable must be a list of error types")
        raise Invalid.new("#{name}.retry.non_retryable types are at most 200 characters") if text.size > 200
        text
      end.uniq.sort!
      types.empty? ? nil : JSON::Any.new(types.map { |t| JSON::Any.new(t) })
    end

    private def references(raw : JSON::Any?, where : String) : Array(JSON::Any)
      return [] of JSON::Any if raw.nil? || raw.raw.nil?
      list = raw.as_a? || raise Invalid.new("#{where}.references must be a list")
      raise Invalid.new("#{where} has more than #{MAX_REFERENCES} references") if list.size > MAX_REFERENCES
      list.map do |item|
        text = item.as_s? || raise Invalid.new("#{where}.references must be strings")
        raise Invalid.new("#{where} has a reference that is not a ${...} path") unless REFERENCE.matches?(text)
        JSON::Any.new(text)
      end.uniq
    end

    private def milliseconds(value : JSON::Any?, field : String) : Int64?
      return if value.nil? || value.raw.nil?
      ms = value.as_i64? || value.as_f?.try(&.to_i64) || raise Invalid.new("#{field} must be a number")
      raise Invalid.new("#{field} must be between 0 and #{Resources::SdkGateway::MAX_WAIT_MS}") unless 0 <= ms <= Resources::SdkGateway::MAX_WAIT_MS
      ms
    end

    private def collect_leaves(nodes : Array(JSON::Any), into : Set(String)) : Nil
      nodes.each do |node|
        if children = node["children"]?
          collect_leaves(children.as_a, into)
        else
          into << node["name"].as_s
        end
      end
    end

    # `after` may close a cycle (`a` after `b`, `b` placed after `a`). The engine would refuse it when it compiles the
    # blueprint, but a blueprint registered while the engine is off is never compiled: check here for both.
    private def check_acyclic!(nodes : Array(JSON::Any)) : Nil
      steps = [] of JoobQPro::Workflows::Step
      SdkBlueprints.place_all(nodes, [] of String, steps)
      deps = steps.to_h { |step| {step.id, step.depends_on} }
      state = {} of String => Symbol
      visit = uninitialized Proc(String, Nil)
      visit = ->(id : String) do
        case state[id]?
        when :done then return
        when :open then raise Invalid.new("blueprint has a dependency cycle through #{Api.clean(id, 64).inspect} (check its after:)")
        end
        state[id] = :open
        (deps[id]? || [] of String).each { |dep| visit.call(dep) }
        state[id] = :done
        nil
      end
      deps.each_key { |id| visit.call(id) }
      check_ancestry!(nodes, deps)
    end

    # What the engine resolves when a node starts (its `only_if`, a child's input) can only use steps that finished
    # before it: its dependencies, transitively. A reference to a parallel sibling or a later step would read null.
    private def check_ancestry!(nodes : Array(JSON::Any), deps : Hash(String, Array(String))) : Nil
      ancestors = {} of String => Set(String)
      closure = uninitialized Proc(String, Set(String))
      closure = ->(id : String) do
        ancestors[id]? || begin
          found = Set(String).new
          (deps[id]? || [] of String).each { |dep| found << dep; found.concat(closure.call(dep)) }
          ancestors[id] = found
        end
      end
      each_leaf(nodes) do |node|
        name = node["name"].as_s
        refs = [] of String
        node["only_if"]?.try { |ref| refs << ref.as_s }
        template_references(node["input"], refs) if node["kind"].as_s == "child"
        refs.each do |ref|
          step = REFERENCE.match(ref).try { |m| m[1] == "steps" ? m[2]? : nil } || next
          next if closure.call(name).includes?(step)
          raise Invalid.new("#{name} refers to #{Api.clean(step, 64).inspect}, which does not run before it (only steps it depends on can be read when it starts)")
        end
      end
    end

    private def each_leaf(nodes : Array(JSON::Any), &block : JSON::Any ->) : Nil
      nodes.each do |node|
        if children = node["children"]?
          each_leaf(children.as_a, &block)
        else
          yield node
        end
      end
    end

    # With the engine off the SDK worker conducts runs itself and would ignore these, which can run a step its author
    # meant to skip: refuse them instead.
    private def refuse_engine_only!(normal : JSON::Any) : Nil
      raise Invalid.new("continue_as_new needs the workflow engine (JOOBQUI_WORKFLOW_ENGINE)") if normal["continue_as_new"]?
      raise Invalid.new("update handlers need the workflow engine (JOOBQUI_WORKFLOW_ENGINE)") if normal["updates"]?
      raise Invalid.new("changes need the workflow engine (JOOBQUI_WORKFLOW_ENGINE)") if normal["changes"]?
      raise Invalid.new("scopes need the workflow engine (JOOBQUI_WORKFLOW_ENGINE)") unless SdkBlueprints.scopes(normal["nodes"].as_a).empty?
      each_leaf(normal["nodes"].as_a) do |node|
        name = node["name"].as_s
        kind = node["kind"].as_s
        raise Invalid.new("#{name} is a child workflow: it needs the workflow engine (JOOBQUI_WORKFLOW_ENGINE)") if kind == "child"
        raise Invalid.new("#{name}.only_if needs the workflow engine (JOOBQUI_WORKFLOW_ENGINE)") if node["only_if"]?
        if node["compensate"]? && kind != "step"
          raise Invalid.new("compensating the #{kind} #{name} needs the workflow engine (JOOBQUI_WORKFLOW_ENGINE)")
        end
      end
    end

    private def check_after(node : JSON::Any, leaves : Set(String)) : Nil
      node["children"]?.try(&.as_a.each { |child| check_after(child, leaves) })
      node["after"]?.try(&.as_a.each do |dep|
        raise Invalid.new("#{node["name"].as_s}.after names an unknown step #{Api.clean(dep.as_s, 64).inspect}") unless leaves.includes?(dep.as_s)
      end)
    end

    private def check_references(node : JSON::Any, leaves : Set(String)) : Nil
      node["children"]?.try(&.as_a.each { |child| check_references(child, leaves) })
      node["references"]?.try(&.as_a.each { |ref| check_reference(ref.as_s, leaves, "step #{node["name"].as_s}") })
      node["compensate"]?.try(&.["references"].as_a.each { |ref| check_reference(ref.as_s, leaves, "step #{node["name"].as_s}") })
      node["only_if"]?.try { |ref| check_reference(ref.as_s, leaves, "#{node["name"].as_s}.only_if") }
      if node["kind"].as_s == "child"
        refs = [] of String
        template_references(node["input"], refs)
        refs.each { |ref| check_reference(ref, leaves, "child #{node["name"].as_s}") }
      end
    end

    # The SDKs' rule for step inputs: `${input...}`, `${steps.<step>.output...}` of a step the blueprint has (or the
    # signals and updates the run received).
    private def check_reference(text : String, leaves : Set(String), where : String) : Nil
      match = REFERENCE.match(text) || raise Invalid.new("#{where}: #{Api.clean(text, 120).inspect} is not a ${input...} or ${steps.<step>.output...} reference")
      return unless match[1] == "steps"
      step = match[2]? || raise Invalid.new("#{where}: ${steps} must name a step")
      raise Invalid.new("#{where} refers to an unknown step #{Api.clean(step, 64).inspect}") unless leaves.includes?(step)
    end

    private def object(fields : Hash(String, JSON::Any)) : JSON::Any
      JSON::Any.new(fields)
    end

    # Sorted keys, no spaces: the same blueprint hashes the same whatever order a language wrote its keys in.
    def canonical(node : JSON::Any) : String
      JSON.build { |builder| SdkBlueprints.canonical(node, builder) }
    end

    def self.canonical(node : JSON::Any, builder : JSON::Builder) : Nil
      if hash = node.as_h?
        builder.object do
          hash.keys.sort!.each do |key|
            builder.string(key)
            canonical(hash[key], builder)
          end
        end
      elsif list = node.as_a?
        builder.array { list.each { |item| canonical(item, builder) } }
      else
        node.to_json(builder)
      end
    end
  end
end
