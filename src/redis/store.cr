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

    def initialize(@config : RedisConfig, pool_size : Int32 = ENV.fetch("REDIS_POOL_SIZE", "500").to_i,
                   pool_timeout : Float64 = ENV.fetch("REDIS_POOL_TIMEOUT", "2.0").to_f64)
      super(host: config.host, port: config.port, password: nil, pool_size: pool_size, pool_timeout: pool_timeout)
      @redis = config.pool(pool_size, pool_timeout)
      @health = JoobQ::RedisHealth.new(@redis, pool_size, pool_timeout)
      @pipeline = JoobQ::RedisPipeline.new(@redis)
      @metrics = JoobQ::RedisMetrics.new(@redis)
      ::Log.for("joobqui.redis").info { "Redis store uses #{config.describe}" }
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
