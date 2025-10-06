require "joobq"
require "joobq_pro"
require "../../jobs/*"

JoobQ.initialize_config_with(:file, "config/joobq.#{ENV["JOOBQ_ENV"] || "development"}.yml")

JoobQ.configure do |_|
  use do |mw|
    mw << JoobQPro::Middleware::Metrics.instance
  end
end
