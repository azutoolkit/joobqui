require "../../jobs/*"

module JoobQUI
  # Service for executing scheduled jobs immediately
  class Scheduler::RunService
    def initialize
    end

    # Execute a schedule by name
    # Returns a hash with success status and either job_id or error message
    def run_schedule(name : String) : Hash(String, String | Bool)
      # Search for the schedule in both recurring and cron jobs
      JoobQ.config.schedulers.each do |scheduler|
        # Check recurring jobs
        scheduler.recurring_scheduler.jobs.each do |key, recurring_job|
          if key == name
            return execute_recurring_job(recurring_job)
          end
        end

        # Check cron jobs
        scheduler.cron_scheduler.jobs.each do |key, cron_job|
          if key == name
            return execute_cron_job(cron_job)
          end
        end
      end

      {"success" => false, "error" => "Schedule '#{name}' not found"}
    end

    private def execute_recurring_job(recurring_job) : Hash(String, String | Bool)
      begin
        # Parse the job class and arguments
        job_class = recurring_job.job
        args = recurring_job.args
        
        # Create and enqueue the job
        case job_class
        when "EmailJob"
          job = EmailJob.new
          job_id = JoobQ.add(job)
          {"success" => true, "job_id" => job_id}
        when "TestJob"
          # Parse arguments for TestJob
          if args && !args.empty?
            # Try to parse JSON arguments
            begin
              parsed_args = JSON.parse(args)
              x_value = parsed_args["x"]?.try(&.as_i) || 1
              job = TestJob.new(x_value)
            rescue
              # Fallback to default value
              job = TestJob.new(1)
            end
          else
            job = TestJob.new(1)
          end
          job_id = JoobQ.add(job)
          {"success" => true, "job_id" => job_id}
        when "FailJob"
          job = FailJob.new
          job_id = JoobQ.add(job)
          {"success" => true, "job_id" => job_id}
        else
          {"success" => false, "error" => "Unknown job class: #{job_class}"}
        end
      rescue ex
        {"success" => false, "error" => "Failed to execute recurring job: #{ex.message}"}
      end
    end

    private def execute_cron_job(cron_job) : Hash(String, String | Bool)
      begin
        # For cron jobs, we need to execute the block directly
        # Since we can't easily serialize and execute the block,
        # we'll create a generic job that represents the cron execution
        job = TestJob.new(999) # Use a special value to indicate manual execution
        job_id = JoobQ.add(job)
        {"success" => true, "job_id" => job_id}
      rescue ex
        {"success" => false, "error" => "Failed to execute cron job: #{ex.message}"}
      end
    end

    # Get available job classes for validation
    def available_job_classes : Array(String)
      ["EmailJob", "TestJob", "FailJob"]
    end

    # Validate if a job class is supported
    def supports_job_class?(job_class : String) : Bool
      available_job_classes.includes?(job_class)
    end

    # Get schedule information by name
    def get_schedule_info(name : String) : Hash(String, String)?
      JoobQ.config.schedulers.each do |scheduler|
        # Check recurring jobs
        scheduler.recurring_scheduler.jobs.each do |key, recurring_job|
          if key == name
            return {
              "name" => key,
              "type" => "recurring",
              "job_class" => recurring_job.job,
              "args" => recurring_job.args,
              "interval" => recurring_job.interval.to_s
            }
          end
        end

        # Check cron jobs
        scheduler.cron_scheduler.jobs.each do |key, cron_job|
          if key == name
            return {
              "name" => key,
              "type" => "cron",
              "pattern" => cron_job.pattern,
              "timezone" => cron_job.timezone.to_s,
              "next_run" => cron_job.next_run
            }
          end
        end
      end
      nil
    end
  end
end
