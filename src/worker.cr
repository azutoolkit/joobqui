require "joobq"
require "joobq_pro"
require "colorize"
require "./config/joobq"
require "./services/log_service"
require "./utils/file_log_backend"

# Colorize.enabled = false

# Initialize log service and file backend
log_service = JoobQUI::LogService.instance
file_backend = JoobQUI::FileLogBackend.new(log_service)

# Attach FileLogBackend to the global logger
Log.setup do |c|
  c.bind "*", :info, file_backend
end

JoobQ.forge
