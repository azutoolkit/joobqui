require "joobq"
require "./config"

# JoobQ keeps one store, `RedisStore.instance`, and has no way to replace it: `@@instance ||= new`. This adds the
# setter. (Upstream, `RedisStore` should take an SSL context and an ACL user, and `instance=` should exist; see the
# notes in `JoobQUI::ConfiguredRedisStore`.)
class JoobQ::RedisStore
  def self.install(store : RedisStore) : RedisStore
    @@instance = store
  end
end

module JoobQUI
  # JoobQ's store over this repository's Redis connection settings (TLS, ACL user, database, unix socket). It builds
  # JoobQ's own store first, which opens no connection until it is used, and then replaces the pool and the helpers
  # that hold it.
  class ConfiguredRedisStore < JoobQ::RedisStore
    getter config : RedisConfig

    # The pool is the size the YAML file gave JoobQ (or REDIS_POOL_SIZE, which wins), not a default of 500 over it.
    def initialize(@config : RedisConfig, pool_size : Int32 = ConfiguredRedisStore.pool_size_now,
                   pool_timeout : Float64 = ConfiguredRedisStore.pool_timeout_now)
      super(host: config.host, port: config.port, password: nil, pool_size: pool_size, pool_timeout: pool_timeout)
      @redis = config.pool(pool_size, pool_timeout)
      @health = JoobQ::RedisHealth.new(@redis, pool_size, pool_timeout)
      @pipeline = JoobQ::RedisPipeline.new(@redis)
      @metrics = JoobQ::RedisMetrics.new(@redis)
      ::Log.for("joobqui.redis").info { "Redis store uses #{config.describe}" }
    end

    def self.pool_size_now : Int32
      ENV["REDIS_POOL_SIZE"]?.try(&.to_i?) || JoobQ.config.store.as?(JoobQ::RedisStore).try(&.pool_size) || 500
    end

    def self.pool_timeout_now : Float64
      ENV["REDIS_POOL_TIMEOUT"]?.try(&.to_f?) || JoobQ.config.store.as?(JoobQ::RedisStore).try(&.pool_timeout) || 2.0
    end

    # Makes this the store of the process: `RedisStore.instance` (which JoobQ Pro and this console use), and the one the
    # configuration hands to queues created from now on. Queues built earlier keep the store they were given.
    def install(joobq : JoobQ::Configure = JoobQ.config) : self
      JoobQ::RedisStore.install(self)
      joobq.store = self
      self
    end

    # Installs a store for the environment's settings, unless they ask for nothing JoobQ's own store lacks (then JoobQ
    # keeps reading REDIS_HOST, REDIS_PORT and REDIS_PASS, and its YAML file, as before).
    def self.install_from_env(redis : RedisConfig = RedisConfig.from_env) : RedisConfig
      new(redis).install if redis.extended?
      redis
    end
  end
end
