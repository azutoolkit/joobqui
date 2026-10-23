require "joobq"
require "joobq_pro"
require "../../jobs/*"

# Register job types with QueueFactory before loading YAML config
JoobQ::QueueFactory.register_job_type(EmailJob)
JoobQ::QueueFactory.register_job_type(FailJob)
JoobQ::QueueFactory.register_job_type(TestJob)

# Reset configuration and load from YAML file
JoobQ.initialize_config_with(:file, "config/joobq.production.yml")
JoobQ.config.middlewares << JoobQPro::Middleware::Metrics.instance

if ARGV.includes?("--worker")
  JoobQ.config.rest_api_enabled = false
  JoobQ.forge
end
