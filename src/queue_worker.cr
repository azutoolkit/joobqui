require "base64"
require "openssl"
require "redis"
require "socket"
require "uri"
require "joobq"
require "joobq_pro"

require "./services/base_service"
require "./services/smtp_client"
require "./services/email_service"
require "./jobs/*"
require "./services/schedules"
require "./initializers/redis/config"
require "./initializers/redis/store"
require "./initializers/payload_keys"
require "./initializers/joobq"

# JoobQ starts its worker loop during configuration when --worker is present.
STDERR.puts "Usage: joobqui-worker --worker"
exit 1
