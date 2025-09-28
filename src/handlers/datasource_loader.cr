module JoobQUI
  class DatasourceLoader
    include HTTP::Handler

    DATA_SOURCES = {
      "remote" => {
        "pool_size" => 10,
        "host"      => "fly-joobq-redis.upstash.io",
        "port"      => 6379,
        "password"  => "21d7a6b09e564fab9561ff5a78cd376e",
      },
      "local" => {
        "pool_size" => 10,
        "host"      => "localhost",
        "port"      => 6379,
        "password"  => nil,
      },
    }

    # Default Redis configuration from environment variables
    def self.default_redis_config
      {
        "pool_size" => 10,
        "host"      => ENV["REDIS_HOST"]? || "localhost",
        "port"      => (ENV["REDIS_PORT"]? || "6379").to_i,
        "password"  => ENV["REDIS_PASSWORD"]?,
      }
    end

    def call(context)
      request = context.request

      puts JoobQ.config.store.inspect

      if db_name = request.query_params["data_source"]?
        data_source = DATA_SOURCES[db_name]
      else
        # Use default configuration from environment variables
        data_source = self.class.default_redis_config
      end

      JoobQ.config.store = JoobQ::RedisStore.new(
        host: data_source["host"].not_nil!.to_s,
        port: data_source["port"].not_nil!.to_i,
        password: data_source["password"]?.try(&.to_s),
        pool_size: data_source["pool_size"].not_nil!.to_i,
      )
      puts "Store: #{JoobQ.config.store.inspect}"

      call_next(context)
    end
  end
end
