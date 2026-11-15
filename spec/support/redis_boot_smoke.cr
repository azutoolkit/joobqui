# The start-up order of src/self_hosted.cr, reduced to the Redis address. The files it requires before it reads the
# bootstrap file load the JoobQ shard (the setup page's connection check needs it), and a class variable of the shard
# reads `JoobQ.config` right there. The bootstrap file's values reach the environment only afterwards, so the
# application's initializer must load JoobQ's configuration again, or a Redis host and port saved by the setup page are
# never used. spec/settings/boot_smoke_spec.cr runs this program WITHOUT REDIS_HOST and REDIS_PORT in its environment
# and reads what it prints.
require "../../src/initializers/secret_files"
require "../../src/services/bootstrap"
require "../../src/services/bootstrap/join"
require "../../src/services/bootstrap/joobq_connect"
require "../../src/services/bootstrap/enrollment"

# What `Bootstrap.apply` does with the saved connections.
ENV["REDIS_HOST"] = ENV["SMOKE_REDIS_HOST"]
ENV["REDIS_PORT"] = ENV["SMOKE_REDIS_PORT"]

require "../../src/joobqui"
store = JoobQ::RedisStore.instance
STDOUT.puts "REDIS-STORE #{store.host}:#{store.port}"
