require "joobq"
require "joobq_pro"
require "../../jobs/*"
require "../schedules"

# Register job types with QueueFactory before loading YAML config
JoobQ::QueueFactory.register_job_type(EmailJob)
JoobQ::QueueFactory.register_job_type(FailJob)
JoobQ::QueueFactory.register_job_type(TestJob)

# The job classes a `schedulers:` entry in the YAML file may name (see JoobQUI::Schedules).
JoobQUI::Schedules::JobTypes.register(EmailJob)
JoobQUI::Schedules::JobTypes.register(FailJob)
JoobQUI::Schedules::JobTypes.register(TestJob)

# Reset configuration and load from YAML file
JoobQ.initialize_config_with(:file, "config/joobq.production.yml")
JoobQ.config.middlewares << JoobQPro::Middleware::Metrics.instance

if ARGV.includes?("--worker")
  JoobQ.config.rest_api_enabled = false
  JoobQUI::Schedules::Runner.default.start # fires the configured schedules, skipping paused ones
  JoobQ.forge
end
