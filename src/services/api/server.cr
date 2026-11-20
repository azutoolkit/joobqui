module JoobQUI::Api
  FEATURES = {
    "workflows" => true, "signals" => true, "queries" => true, "time_travel" => true, "queue_pause" => true,
    "queue_concurrency" => true, "dlq_bulk" => true, "worker_registry" => true,
    "latency_percentiles" => true, "latency_by_queue" => true, "realtime_stream" => true, "schedules" => true,
    # What the workflow engine in this build can do (the routes behind each need it).
    "search_attributes" => {{ JoobQPro::Workflows.has_constant?("Visibility") }},
    "workflow_schedules" => {{ JoobQPro::Workflows.has_constant?("Schedules") }},
    "workflow_versioning" => {{ JoobQPro::Workflows.has_constant?("Change") }},
    "continue_as_new" => {{ JoobQPro::Workflows.has_constant?("Continuations") }},
    "workflow_updates" => {{ JoobQPro::Workflows.has_constant?("Updates") }},
    "workflow_replay" => {{ JoobQPro::Workflows.has_constant?("Replay") }},
    "workflow_build_ids" => {{ JoobQPro::Workflows.has_constant?("BuildIds") }},
    "workflow_scopes" => {{ JoobQPro::Workflows.has_constant?("Scopes") }},
    # Streaming the audit log to a SIEM: an Enterprise licence, read on each `GET /capabilities` (`Server#enterprise`).
    "siem_streaming" => false,
  }

  # Wires the API together: resources on a router, the handler in front of them, the live stream and
  # the sampler behind them. `handler` goes into the HTTP stack; `start` launches the background fibers.
  class Server
    SAMPLE_EVERY = 5.seconds
    PURGE_POLL   = 1.minute

    getter handler : Handler
    getter hub : Stream::Hub
    getter sampler : Telemetry::Sampler
    getter latency : Telemetry::LatencySampler
    # The workflow engine client, built only with a valid Pro licence (nil otherwise; the Pro routes answer 402).
    @pro_client : JoobQPro::Workflows::Client?
    getter metrics : Metrics::Handler
    # The calls counted so far (a scrape reads them).
    getter requests : Metrics::Requests
    @retention : Retention?
    @workflow_scheduler : WorkflowScheduler?
    # The engine conducting workflows here, SDK ones included (a conductor-only joobq-pro Worker: it decides runs, runs
    # no step). Present whenever there is a Pro licence.
    @conductor : JoobQPro::Workflows::Worker?
    # Alerting is a Pro feature; these are nil without a valid Pro licence.
    @alerts : JoobQPro::Alerting::AlertManager?
    @alert_rules : Resources::Alerts?
    getter router : Azu::Router
    # The API's private Azu configuration and app: the resources' endpoints are routed on them.
    getter config : Azu::Configuration
    getter app : Azu::App
    getter sdk_gateway : Resources::SdkGateway
    @siem : Siem::Runner?
    @siem_stop = ::Channel(Nil).new

    # The engine conducting workflows in this process (with a Pro licence), started by `start`.
    def conductor : JoobQPro::Workflows::Worker?
      @conductor
    end

    # The workflow engine client, present only with a valid Pro licence.
    def pro_client? : JoobQPro::Workflows::Client?
      @pro_client
    end

    # The workflow engine client for a Pro-backed path; raises `402 pro_required` when the deployment is unlicensed.
    def client : JoobQPro::Workflows::Client
      @pro_client || raise ProRequired.new
    end

    def initialize(authenticator : Authenticator, versions : Hash(String, String),
                   credentials : Credentials = NoCredentials.new, catalog : QueueCatalog = ConfiguredQueues.new,
                   store : JoobQ::RedisStore = JoobQ::RedisStore.instance,
                   workflows : JoobQPro::Workflows::Store? = nil, connect : (-> ::Redis)? = nil,
                   ping_every : Time::Span = Stream::Gate::PING_EVERY, max_streams : Int32 = Stream::Gate::MAX_CLIENTS,
                   sign_up : SignUp = SignUp.from_env,
                   schedules : JoobQUI::Schedules::Catalog = JoobQUI::Schedules::Catalog.from_config(dynamic: JoobQUI::Schedules::SdkStore.new(JoobQ::RedisStore.instance.redis)),
                   alerts : JoobQPro::Alerting::AlertManager? = nil,
                   channels : Notifications::ChannelStore = Notifications::MemoryChannelStore.new,
                   mailer : Notifications::Dispatcher::Mailer = Notifications::Dispatcher.no_mailer,
                   egress : Notifications::Egress = Notifications::Egress.new,
                   @audit : AuditLog = NoAuditLog.new, tokens : TokenStore? = nil, directory : Directory? = nil,
                   @audit_retention : Time::Span? = nil, audit_throttle : AuditThrottle? = nil, verify_email : Bool = false,
                   mfa : Mfa::Service? = nil, sso : Sso::Flow? = nil, identity_info : Sso::Info? = nil,
                   governance : Api::Governance? = nil, retention : Retention::Settings? = nil,
                   @workflow_attributes : Array(DeclaredAttributes::Declared) = [] of DeclaredAttributes::Declared,
                   workflow_scheduler : Bool = false, archive : WorkflowArchive? = nil,
                   settings : ::JoobQUI::Settings::Admin? = nil, worker_join : WorkerJoin::Setup? = nil,
                   @enterprise : -> Bool = -> { false }, siem_egress : Notifications::Egress? = nil)
      @store = store
      @siem_egress = siem_egress || Notifications::Egress.new
      redis = store.redis
      workflows ||= JoobQPro::Workflows::Store.new(redis)
      # The SDK gateway's listener holds a subscription, which reads nothing for as long as nothing is published: it
      # gets a connection without a command timeout. With the stream's (`Server.connect`, whose timeout outlasts an
      # XREAD BLOCK) the subscription ended after every 10 quiet seconds, and the gateway heard nothing while it
      # subscribed again.
      listen = connect || -> { Server.subscription }
      connect ||= -> { Server.connect }
      dead = JoobQ::DeadLetterQueue.new(redis)
      workers = -> { JoobQ::WorkerRegistry.all(redis) }
      configured = catalog
      catalog = ObservedQueues.new(configured, redis, workers)
      @sampler = Telemetry::Sampler.new(-> { Server.processed(redis) })
      @latency = Telemetry::LatencySampler.new(-> { JoobQ::Latency.read(redis) })
      # Pro-backed objects are built only with a valid Pro licence; without one, Core still boots and the Pro routes
      # answer 402 (see JoobQUI::Pro). The workflow Store and DefinitionCache do not need a licence to construct.
      @pro_client = pro_client = Pro.try { JoobQPro::Workflows::Client.new(workflows, archive: archive.try(&.archive)) }
      # No scheduler here (JOOBQUI_WORKFLOW_SCHEDULER fires schedules) and no build: SDK runs are never pinned to one.
      @conductor = pro_client.try { JoobQPro::Workflows::Worker.new(workflows,
        activity_workers: 0, scheduler: false, build_id: nil, transport: store, archive: archive.try(&.archive)) }
      definitions = JoobQPro::Workflows::DefinitionCache.new(workflows)
      @telemetry = Resources::Telemetry.new(@sampler, @latency, workflows, dead, workers)
      @alerts = alerting = alerts || Pro.try { JoobQPro::Alerting::AlertManager.instance }
      @alert_rules = alert_rules = alerting.try { |manager| Resources::Alerts.new(manager, redis) }
      @dispatcher = Notifications::Dispatcher.new(channels, egress, mailer, redis: redis, leader: -> { Leaders.leader?("alerts") })

      config = AzuAuth.configure(Azu::Configuration.new)
      config.router.head_wrapping = false
      @config = config
      @app = Azu::App.new(config)
      router = config.router
      @router = router
      retention_settings = retention || Retention::Settings.new
      # Whether this deployment has a valid JoobQ Pro licence. The console reads `pro` and the Pro-family feature flags
      # to hide (or explain) Pro features instead of calling a route that answers 402. Decided on every call: a key
      # that lapses or is renewed while the server runs shows at once, as the routes themselves already answer.
      # A key that lapsed still built the engine client above (joobq-pro 0.6): runs in flight stay visible and can be
      # signalled or cancelled, while starting one answers 402. The workflow routes exist only when the client was
      # built at start, so a server started without a key reports no Pro until it restarts with one.
      engine_built = !pro_client.nil?
      has_settings = !settings.nil?
      has_worker_join = !worker_join.nil?
      features = -> do
        pro = engine_built && Pro.available?
        Server.features(pro, archive, retention_settings, settings: has_settings, worker_join: has_worker_join,
          lapsed: engine_built && !pro && Pro.lapsed?)
      end
      Resources::Capabilities.new(features, versions, sign_up, identity_info || sso.try(&.config.info) || Sso::Info.off, enterprise).routes(router)
      Resources::Session.new(credentials, mfa: mfa).routes(router)
      sso.try { |flow| Resources::SingleSignOn.new(flow, credentials, @audit).routes(router) }
      mfa.try { |service| Resources::TwoFactor.new(service, credentials).routes(router) }
      Resources::Accounts.new(credentials, sign_up, Invites.new(redis), verify_email: verify_email).routes(router)
      Resources::Recovery.new(credentials).routes(router)
      queues = Resources::Queues.new(@store, catalog, dead, workers, @sampler)
      queues.routes(router)
      Resources::DeadLetters.new(dead, catalog).routes(router)
      Resources::Workers.new(workers).routes(router)
      Resources::Jobs.new(JobBrowser.new(redis, catalog, dead), catalog).routes(router)
      Resources::Exports.new(-> { queues.list }, dead, catalog).routes(router)
      @telemetry.routes(router)
      schedule_state = JoobQUI::Schedules::State.new(redis)
      Resources::Schedules.new(schedules, schedule_state, @store, Resources::SchedulePresenter.new(schedule_state, schedules)).routes(router)
      blueprints = SdkBlueprints.new(redis)
      # The scheduler (and operator trigger/backfill) start scheduled runs through the engine client; the engine conducts
      # them like any other run. Nil (with its schedules) without a Pro licence.
      engine_schedules = pro_client.try { |client| JoobQPro::Workflows::Schedules.new(workflows, client) }
      @workflow_scheduler = engine_schedules.try { |es| WorkflowScheduler.new(es) } if workflow_scheduler
      # The console's workflow routes drive the joobq-pro engine; they exist only with a Pro licence. Without one the
      # console hides them (capabilities `pro` is false) and the SDK gateway's workflow routes answer 402.
      workflow_reads = nil
      attribute_routes = nil
      workflow_lifecycle = nil
      if pro_client
        presenter = Resources::WorkflowPresenter.new(definitions, pro_client.builds)
        workflow_reads = Resources::Workflows.new(pro_client, workflows, presenter)
        workflow_reads.routes(router)
        Resources::WorkflowDefinitions.new(workflows, redis).routes(router)
        attribute_routes = Resources::SearchAttributeRoutes.new(pro_client, presenter)
        attribute_routes.routes(router)
        workflow_lifecycle = Resources::WorkflowLifecycle.new(pro_client, workflows, presenter)
        workflow_lifecycle.routes(router)
        engine_schedules.try do |es|
          Resources::WorkflowSchedules.new(es, workflows, presenter, workflow_scheduler, retention_settings.workflows_after.try(&.total_days.to_i)).routes(router)
        end
        Resources::WorkflowRetention.new(retention_settings, redis, archive).routes(router)
        Resources::WorkflowBuilds.new(pro_client, workflows, presenter).routes(router)
        Resources::WorkflowScopes.new(pro_client, presenter).routes(router)
        Resources::WorkflowArchiveRoutes.new(archive.try(&.archive), workflows, presenter).routes(router)
        Resources::WorkflowBulk.new(pro_client, workflows).routes(router)
      end
      alert_rules.try(&.routes(router))
      Resources::NotificationChannels.new(channels, @dispatcher, redis).routes(router)

      Resources::AuditTrail.new(@audit).routes(router)
      tokens.try { |known| Resources::Tokens.new(known).routes(router) }
      directory.try { |known| Resources::Users.new(known).routes(router) }
      governance.try { |known| Resources::Governance.new(known, @audit).routes(router) }
      # The Settings page and the Licence card: the self-hosted server only.
      settings.try { |admin| Resources::ServerSettings.new(admin, @audit, enterprise).routes(router) }
      # Join tokens and the bundle of workers that joined by token: the self-hosted server only.
      worker_join.try { |setup| Resources::WorkerJoin.new(setup.store, setup.bundle, @audit, setup.tls).routes(router) }
      @retention = retention.try do |settings|
        # Workflow pruning/archiving needs the engine client; the retention of audit and dead letters does not, so
        # retention still runs with no Pro licence, just without the workflow lambdas (nil is accepted).
        prune = pro_client.try { |c| ->(before : Time, limit : Int32) { c.prune(before, limit) } }
        archive_failures = pro_client.try { |c| -> { c.archive_failures } }
        Retention.new(redis, @audit, settings, prune: prune, archive: !archive.nil?,
          archive_failures: archive_failures, exists: ->(id : String) { workflows.exists?(id) }, archive_dir: archive.try(&.dir))
      end

      Resources::ApiDescription.new(@app, versions["joobqui"]? || "0").routes(router)
      @sdk_gateway = Resources::SdkGateway.new(@store, workflows, pro_client, versions["joobqui"]? || ::JoobQUI::VERSION, blueprints,
        SdkNotify.new(redis, listen), JoobQUI::Schedules::SdkStore.new(redis), engine_schedules, workflow_reads, attribute_routes,
        workflow_lifecycle: workflow_lifecycle)
      @sdk_gateway.routes(router)

      @hub = Stream::Hub.new(connect, redis)
      @requests = requests = Metrics::Requests.new
      # A scrape reads the registered workers for the queue list and for their count: read them once.
      memo = Metrics::Memo.new(1.second) { workers.call }
      scrape_workers = -> { memo.call }
      scrape_queues = Resources::Queues.new(@store, ObservedQueues.new(configured, redis, scrape_workers), dead, scrape_workers, @sampler)
      @handler = Handler.new(config, @app, authenticator, Stream::Gate.new(@hub, ping_every, max_streams), requests, @audit, audit_throttle || RedisAuditThrottle.new(redis))
      @metrics = Metrics::Handler.new(authenticator, Metrics::Collector.new(->(limit : Int32) { scrape_queues.list(limit) }, -> { Server.processed(redis) },
        -> { JoobQ::Latency.read(redis) }, -> { memo.call.size },
        -> { JoobQPro::Workflows::WorkflowStatus.values.to_h { |status| {status.to_s.underscore, workflows.count(status)} } },
        requests, versions, workflow_pruned: -> { Retention.workflow_pass(redis)[1] },
        workflow_archived: archive ? -> { Retention.archive_pass(redis).archived } : nil,
        workflow_archive_failures: archive ? -> { Retention.archive_pass(redis).failures } : nil,
        workflow_skipped: -> { Retention.archive_pass(redis).skipped }))
    end

    # Makes a workflow startable from the API (workers run it, wherever they are). A no-op without a Pro licence:
    # there is no engine to register it with, and the Pro routes answer 402.
    def register(definition : JoobQPro::Workflows::Definition | JoobQPro::Workflows::Blueprint) : self
      @pro_client.try(&.register(definition))
      self
    end

    # The console capability flags. The workflow-engine and Pro-metrics features are reported on only when this
    # deployment has a valid Pro licence, so the console hides them rather than calling a route that answers 402.
    # `workflow_retention`/`workflow_archive` also depend on their settings being on; `server_settings` on the server
    # being the self-hosted one.
    def self.features(pro : Bool, archive : WorkflowArchive?, retention_settings : Retention::Settings, settings : Bool = false,
                      worker_join : Bool = false, lapsed : Bool = false) : Hash(String, Bool)
      engine = pro || lapsed # the workflow engine answers: fully, or (lapsed) for what is already in flight
      FEATURES.dup.tap do |map|
        # The Settings page and the Licence card (`/settings`): the self-hosted server only.
        map["server_settings"] = settings
        # Settings → Workers (join tokens, `/worker-join-tokens`): the self-hosted server only.
        map["worker_join"] = worker_join
        map["workflow_retention"] = engine && !retention_settings.workflows_after.nil?
        map["workflow_archive"] = engine && !archive.nil?
        map["pro"] = pro
        # The Pro key is genuine but past its expiry and grace: new Pro work is refused until it is renewed.
        map["pro_lapsed"] = lapsed
        PRO_FEATURES.each do |feature|
          on = VALID_KEY_FEATURES.includes?(feature) ? pro : engine
          map[feature] = on && (map[feature]? != false)
        end
      end
    end

    # The Pro features joobq-pro refuses outright on a lapsed key; the rest keep serving what is in flight.
    VALID_KEY_FEATURES = %w[latency_percentiles latency_by_queue]

    # The capability flags that require a Pro licence; reported off when there is none (the others are Core).
    PRO_FEATURES = %w[workflows signals queries time_travel latency_percentiles latency_by_queue search_attributes
      workflow_schedules workflow_versioning continue_as_new workflow_updates workflow_replay workflow_build_ids
      workflow_scopes]

    # Builds the canonical OpenAPI 3.1 document for the Console API (`/api/v1`) from an in-memory server instance.
    def self.openapi_document(version : String = "spec") : Azu::OpenAPI::Document
      server = new(
        Authenticators.new([] of Authenticator),
        {"joobqui" => version},
        catalog: StaticQueues.new({"default" => 4}),
        sign_up: SignUp::Open,
        audit: MemoryAuditLog.new,
        tokens: MemoryTokenStore.new,
        directory: MemoryDirectory.new,
        settings: Server.described_settings,
        worker_join: WorkerJoin::Setup.new(WorkerJoin::MemoryStore.new, -> { WorkerJoin::Bundle.build({} of String => String, nil, nil) })
      )
      Resources::ApiDescription.document(server.app, version)
    end

    # The self-hosted server's Settings routes, for the document only: nothing behind them is ever called.
    def self.described_settings : ::JoobQUI::Settings::Admin
      untested = ::JoobQUI::Bootstrap::ConnectionCheck::Result.new(false, "Not tested.")
      ::JoobQUI::Settings::Admin.new(::JoobQUI::Bootstrap::Store.new(File.tempname("joobqui-openapi"), {} of String => String),
        ::JoobQUI::Settings::MemoryStore.new, ::JoobQUI::Settings::NoSealer.new, env: {} of String => String,
        operator: Set(String).new, started: {} of String => String?, started_license: nil,
        redis_check: ->(_values : Hash(String, String)) { untested }, postgres_check: ->(_url : String) { untested },
        smtp_check: ->(_values : Hash(String, String), _to : String) { untested })
    end

    # `JOOBQUI_ALERT_NOTIFICATIONS=off` (also false, 0, no, disabled) keeps this instance from sending alert notifications.
    def self.notifications_off?(value : String? = ENV["JOOBQUI_ALERT_NOTIFICATIONS"]?) : Bool
      {"off", "false", "0", "no", "disabled"}.includes?(value.try(&.strip.downcase))
    end

    def start : self
      JoobQ::Events.subscribe(JoobQ::RedisEventSink.new(@store.redis)) # events this process emits reach the stream too
      ::JoobQUI::Boot.retry("reading the event stream") { @hub.start }
      spawn(name: "api-sampler") { sample_forever }
      # Alerting is a Pro feature; without a licence there is no alert manager, so nothing to sync, watch or wire.
      if alert_rules = @alert_rules
        # The alert manager calls its handlers when an alert fires or resolves, so notifications need no polling fiber.
        alert_rules.sync
        alert_rules.watch
        unless Server.notifications_off?
          # Every instance evaluates the rules, but only the holder of the "alerts" lease sends (the dispatcher asks).
          Leaders.start("alerts", @store.redis)
          @alerts.try(&.add_handler(Notifications::AlertNotifier.new(@dispatcher)))
        end
      end
      # Every instance has the retention, but one purges: the holder of the "retention" lease.
      @audit_retention.try { |keep| spawn(name: "audit-retention") { purge_audit_forever(keep, Leaders.start("retention", @store.redis)) } }
      @retention.try(&.start)
      register_workflow_attributes
      @workflow_scheduler.try(&.start)
      @conductor.try(&.start)
      @sdk_gateway.start
      @siem ||= start_siem unless @audit.is_a?(NoAuditLog)
      self
    end

    # Streams the audit log from its own fiber: the request that writes a row never waits on the destination.
    private def start_siem : Siem::Runner
      @siem_stop = ::Channel(Nil).new
      leader = Leaders.start("siem", @store.redis)
      config = -> { {url: Server.live("JOOBQUI_SIEM_URL"), token: Server.live("JOOBQUI_SIEM_TOKEN")} }
      backlog = -> { (::JoobQUI::Settings::Live.value("JOOBQUI_SIEM_MAX_BACKLOG").try(&.strip.to_i?) || 100_000).clamp(1000, 10_000_000) }
      streamer = Siem::Streamer.new(@audit, @store.redis, @siem_egress, config, -> { Time.utc }, leader.owner, backlog)
      Siem::Runner.new(streamer, Siem::Backoff.new(-> { Random.rand(-1.0..1.0) }), -> { leader.leader? }, @enterprise,
        -> { !Server.live("JOOBQUI_SIEM_URL").nil? && !Server.live("JOOBQUI_SIEM_TOKEN").nil? }, ->siem_pause(Time::Span), stop_wait: 3.seconds).start
    end

    # The runner's wait, cut short by `stop`.
    private def siem_pause(span : Time::Span) : Nil
      select
      when @siem_stop.receive?
      when timeout(span)
      end
    end

    # A live setting, nil when blank.
    def self.live(name : String) : String?
      ::JoobQUI::Settings::Live.value(name).presence
    end

    # Stops the retention fiber, waiting for a pass in progress. (The other fibers run until the process ends.)
    def stop : Nil
      @conductor.try(&.stop) # joobq-pro before JoobQ (see src/initializers/shutdown.cr)
      @retention.try(&.stop)
      @workflow_scheduler.try(&.stop)
      @sdk_gateway.stop
      @siem_stop.close unless @siem_stop.closed?
      @siem.try(&.stop)
    end

    # Registers the search attribute names the deployment declared. Registering needs Redis: a failure is logged, and
    # the server goes on (the same names are tried again at the next start, or by an admin through the API).
    def register_workflow_attributes : Nil
      return if @workflow_attributes.empty?
      client = @pro_client || return # search attributes live in the engine, a Pro feature

      known = client.visibility.schema
      DeclaredAttributes.register(client.visibility, @workflow_attributes)
      now = client.visibility.schema
      # Names this start added, as the system did them (the audit log should show who made the schema grow).
      (now.keys - known.keys).sort!.each { |name| @audit.record("system", "", "local", "workflow.attribute_register", name, "#{now[name].wire} (JOOBQUI_WORKFLOW_ATTRIBUTES)") }
    rescue ex : ::Redis::Error
      Handler::Log.error(exception: ex) { "Could not register the search attributes of JOOBQUI_WORKFLOW_ATTRIBUTES" }
    end

    # Removes audit events older than the retention at startup and then daily, and says so in the log it keeps.
    def purge_audit(keep : Time::Span) : Int64
      removed = @audit.purge(Time.utc - keep)
      @audit.record("system", "", "local", "audit.purge", "older than #{keep.total_days.to_i} days", "#{removed} removed") if removed > 0
      removed
    end

    # Cumulative jobs processed per queue, as JoobQ's workers count them.
    def self.processed(redis : ::Redis::PooledClient) : Hash(String, Int64)
      redis.hgetall(JoobQ::Keys.stat("processed")).transform_values { |count| count.to_i64? || 0_i64 }
    end

    # A dedicated (non-pooled) connection for blocking reads. It must reach the same database as
    # `RedisStore`, which connects to database 0 with these same settings. The command timeout outlasts
    # the reader's `XREAD BLOCK`, so a half-open connection fails and is replaced instead of hanging.
    def self.connect : ::Redis
      RedisConfig.current.client(connect_timeout: 5.seconds, command_timeout: Stream::Hub::BLOCK_MS.milliseconds + 8.seconds)
    end

    # A dedicated connection for a subscription (PSUBSCRIBE): no command timeout, because a subscription is silent
    # until something is published, however long that takes.
    def self.subscription : ::Redis
      RedisConfig.current.client(connect_timeout: 5.seconds, command_timeout: nil)
    end

    # The `metrics.tick` event: headline numbers, the newest percentiles of all queues together and of each queue.
    def tick_payload : String
      {ts: Time.utc.to_unix_ms, kpis: @telemetry.kpis, latency: @telemetry.latest_latency,
       latency_by_queue: @telemetry.latest_latency_by_queue}.to_json
    end

    private def sample_forever : Nil
      loop do
        sample("throughput") { @sampler.tick }
        sample("latency") { @latency.tick }
        @hub.broadcast("metrics.tick", tick_payload)
        sleep SAMPLE_EVERY
      rescue ex
        Handler::Log.warn(exception: ex) { "Sampling failed" }
        sleep SAMPLE_EVERY
      end
    end

    # Purges only while `leader` says this instance leads; nil when it does not.
    def purge_audit_as_leader(keep : Time::Span, leader : -> Bool) : Int64?
      purge_audit(keep) if leader.call
    end

    # Looks every minute and purges when this instance leads and a day has passed since it last did (a new leader
    # purges at once, which does no harm: the purge only removes what is already past the retention).
    private def purge_audit_forever(keep : Time::Span, leader : Leader) : Nil
      last = nil
      loop do
        if leader.leader? && (last.nil? || Time.instant - last >= 1.day)
          last = Time.instant
          begin
            purge_audit_as_leader(keep, -> { leader.leader? })
          rescue ex
            AuditLog::LOG.error(exception: ex) { "Audit retention purge failed; will try again in a day" }
          end
        end
        sleep PURGE_POLL
      end
    end

    # One failing source (a Redis error, an unreadable field) must not silence the others or the live stream.
    private def sample(what : String, & : ->) : Nil
      yield
    rescue ex
      Handler::Log.warn(exception: ex) { "Sampling #{what} failed" }
    end
  end
end
