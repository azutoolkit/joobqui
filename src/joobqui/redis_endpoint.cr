require "json"
require "redis"
require "joobq/store"
require "joobq/redis_endpoint"
require "joobq/redis_health"
require "joobq/redis_pipeline"
require "joobq/redis_metrics"
require "joobq/redis_store"
require "uri"

# Strict SaaS parser extension; parsing does not authorize a destination.
# Loading the engine types does not configure or instantiate an engine store.
module JoobQ
  class RedisStore::Endpoint
    getter host : String
    getter port : Int32
    getter database : Int32
    getter user : String
    getter password : String

    def self.parse(url : String) : self
      new(url)
    end

    def initialize(url : String)
      raise ArgumentError.new("Invalid Redis endpoint") if url.bytesize > 4096 || url.count('@') != 1 || url.includes?('\\') || /%(?![0-9a-fA-F]{2})/.matches?(url) || url.each_char.any? { |c| c.whitespace? || c.ascii_control? }
      raise ArgumentError.new("Invalid Redis endpoint") unless /\Arediss:\/\/[^\/@?#]+@(?:\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(?::[0-9]{1,5})?(?:\/[0-9]{1,3})?\z/.matches?(url)
      uri = Endpoint.parse_uri(url)
      raise ArgumentError.new("Redis requires TLS and explicit ACL credentials") unless uri.scheme == "rediss" && uri.user && uri.password && !uri.query && !uri.fragment
      @host = uri.hostname.to_s
      raise ArgumentError.new("Invalid Redis hostname") unless /\A(?:[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?|[0-9a-fA-F:]+)\z/.matches?(@host) && !@host.includes?("..") && !@host.ends_with?('.')
      unless @host.includes?(':')
        raise ArgumentError.new("Invalid Redis hostname") unless @host.bytesize <= 253 && @host.split('.').all? { |label| /\A[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\z/.matches?(label) }
      end
      @port = uri.port || 6379
      @user = URI.decode(uri.user.not_nil!)
      @password = URI.decode(uri.password.not_nil!)
      path = uri.path
      raise ArgumentError.new("Invalid Redis database") unless path.empty? || /\A\/\d{1,3}\z/.matches?(path)
      @database = path.empty? ? 0 : path[1..].to_i
      raise ArgumentError.new("Invalid Redis endpoint") unless !@host.empty? && (1..65535).includes?(@port) && !@user.empty? && !@password.empty? && !(@user + @password).each_char.any?(&.ascii_control?)
    end

    def self.parse_uri(value : String) : URI
      URI.parse(value)
    rescue
      raise ArgumentError.new("Invalid Redis endpoint")
    end

    def inspect(io : IO) : Nil
      io << "#<JoobQ::RedisStore::Endpoint [sealed]>"
    end
  end
end
