require "./admin"
require "./pg_store"

module JoobQUI::Settings
  # Replacing the running process from the Settings page: the server stops the way SIGTERM stops it (no new requests,
  # the ones in flight finish, then `JoobQUI::Shutdown`'s order: API, workflow workers, queues, leases) and the process
  # then executes itself again, so it starts with the saved settings.
  module Restart
    @@requested = Atomic(Bool).new(false)

    def self.requested? : Bool
      @@requested.get
    end

    # Stops the server shortly after the answer has gone out; a second request while one is under way does nothing.
    def self.request(stop : -> Nil = -> { Azu::App.default.stop; nil }) : Nil
      return unless @@requested.compare_and_set(false, true)[1]
      ::Log.for("joobqui.settings").info { "Restarting to apply the saved settings." }
      spawn(name: "joobqui-settings-restart") do
        sleep 300.milliseconds
        stop.call
      end
    end

    # Starts the same binary again with the operator's original environment (`Bootstrap.original_environment`), not this
    # process's: that one also holds what the bootstrap file and the saved settings filled in at the start.
    def self.exec!(env : Hash(String, String) = Bootstrap.original_environment) : NoReturn
      STDOUT.flush
      STDERR.flush
      if env.empty?
        Process.exec(Process.executable_path || PROGRAM_NAME, ARGV)
      else
        Process.exec(Process.executable_path || PROGRAM_NAME, ARGV, env: env, clear_env: true)
      end
    end
  end

  # The Settings page of the self-hosted web process, wired to the bootstrap file, the `settings` table, the portal
  # and this process's licence check-ins.
  def self.self_hosted(verifier : Licensing::DeploymentVerifier, connector : Bootstrap::Connector,
                       redis : ::Redis::PooledClient = JoobQ::RedisStore.instance.redis) : Admin
    admin = Admin.new(Boot.bootstrap_store || Bootstrap::Store.default, PgStore.new, BoxSealer.new,
      connector: connector,
      runtime: -> { Runtime.new(verifier.status, verifier.eligible?, verifier.tier, verifier.last_successful_heartbeat).as(Runtime?) },
      notify: -> { redis.incr(Live::VERSION_KEY); nil },
      restart: -> { Restart.request })
    admin.reload = -> { Live.replace(admin.live_values) }
    admin
  end

  # Applies the live settings now and whenever another instance saves (the version key changes).
  def self.watch_live(admin : Admin, redis : ::Redis::PooledClient = JoobQ::RedisStore.instance.redis) : Atomic(Bool)
    Live.on_change { Api::Request.client_ip_header = Live.value("JOOBQUI_CLIENT_IP_HEADER").try(&.strip.presence) }
    Live.watch(-> { redis.get(Live::VERSION_KEY) }, admin.reload)
  end
end
