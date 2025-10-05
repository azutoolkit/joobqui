require "joobq"
require "joobq_pro"
require "colorize"
require "./config/joobq"

# Colorize.enabled = false

# # Attach RedisLogBackend to the global logger
# Log.setup do |c|
#   c.bind "*", :info, JoobQPro::Log::Backend.new("ws://localhost:4000/joobq/logs")
# end

JoobQ.forge
