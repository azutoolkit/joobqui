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

    def call(context)
      request = context.request

      puts JoobQ.config.store.inspect

      if db_name = request.query_params["data_source"]?
        data_source = DATA_SOURCES[db_name]

        JoobQ.config.store = JoobQ::RedisStore.new(
          host: data_source["host"].not_nil!.to_s,
          port: data_source["port"].not_nil!.to_i,
          password: data_source["password"].not_nil!.to_s,
          pool_size: data_source["pool_size"].not_nil!.to_i,
        )
        puts "Store: #{JoobQ.config.store.inspect}"
      end

      call_next(context)
    end
  end
end
