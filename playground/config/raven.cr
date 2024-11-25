
# require "raven/integrations/http/handler"
# require "../handlers/raven_http_handler"

Raven.configure do |config|
  config.dsn = "https://0bc7049efa349f54e85865c2e38d862e@o312432.ingest.us.sentry.io/4508356363026432"
  config.environments = %w(development staging production)
  config.async = true
  config.connect_timeout = 3.seconds
  config.sample_rate = 0.50
  config.current_environment = "development"
end

Log.builder.bind "*", :info, Raven::LogBackend.new(
  record_breadcrumbs: true,
  capture_exceptions: false,
  capture_all: false,
)
