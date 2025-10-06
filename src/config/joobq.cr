require "joobq"
require "joobq_pro"
require "colorize"
require "../../jobs/*"
require "../../src/services/log_service"
require "../../src/utils/file_log_backend"

# Colorize.enabled = false


JoobQ.configure do |_|
  use do |mw|
    mw << JoobQPro::Middleware::Metrics.instance
  end
end

if ARGV.includes?("--worker")
  # Initialize log service and file backend
  log_service = JoobQUI::LogService.instance
  file_backend = JoobQUI::FileLogBackend.new(log_service)

  # Attach FileLogBackend to the global logger
  Log.setup do |c|
    c.bind "*", :info, file_backend
  end

  JoobQ.config.rest_api_enabled = false
end
