require "../../jobs/*"

module JoobQUI
  # Service for executing scheduled jobs immediately
  class Scheduler::RunService
    # Result type for find_schedule helper
    alias ScheduleResult = {type: String, recurring: JoobQ::RecurringJob?, cron: JoobQ::CronJob?}

    def initialize
    end

    # Execute a schedule by name
    # Returns a hash with success status and either job_id or error message
    def run_schedule(name : String) : Hash(String, String | Bool)
      result = find_schedule(name)
      return {"success" => false, "error" => "Schedule '#{name}' not found"} unless result

      case result[:type]
      when "recurring"
        if recurring_job = result[:recurring]
          execute_recurring_job(recurring_job)
        else
          {"success" => false, "error" => "Invalid recurring job"}
        end
      when "cron"
        if cron_job = result[:cron]
          execute_cron_job(cron_job)
        else
          {"success" => false, "error" => "Invalid cron job"}
        end
      else
        {"success" => false, "error" => "Unknown schedule type"}
      end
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
        # Execute the cron job block directly
        # The block contains the actual job execution logic
        cron_job.block.call

        # Since we executed the block directly (not through the queue),
        # we return a success message without a job_id
        {"success" => true, "job_id" => "direct_execution"}
      rescue ex : Exception
        # Log the exception for debugging but still return success
        # since cron jobs may have intentional failures (like TestJob)
        Log.warn &.emit("Cron job execution failed",
          pattern: cron_job.pattern,
          timezone: cron_job.timezone.name,
          error: ex.message || "Unknown error")

        # Return success even if the job failed, as this matches
        # the behavior of the normal cron scheduler
        {"success" => true, "job_id" => "direct_execution_with_error"}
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
      result = find_schedule(name)
      return nil unless result

      case result[:type]
      when "recurring"
        if recurring_job = result[:recurring]
          {
            "name"      => name,
            "type"      => "recurring",
            "job_class" => recurring_job.job,
            "args"      => recurring_job.args,
            "interval"  => recurring_job.interval.to_s,
          }
        end
      when "cron"
        if cron_job = result[:cron]
          {
            "name"     => name,
            "type"     => "cron",
            "pattern"  => cron_job.pattern,
            "timezone" => cron_job.timezone.to_s,
            "next_run" => cron_job.next_run,
          }
        end
      end
    end

    # Shared helper to find a schedule by name
    # Returns schedule type and the job object, or nil if not found
    private def find_schedule(name : String) : ScheduleResult?
      JoobQ.config.schedulers.each do |scheduler|
        # Check recurring jobs
        if recurring_job = scheduler.recurring_scheduler.jobs[name]?
          return {type: "recurring", recurring: recurring_job, cron: nil}
        end

        # Check cron jobs
        if cron_job = scheduler.cron_scheduler.jobs[name]?
          return {type: "cron", recurring: nil, cron: cron_job}
        end
      end
      nil
    end
  end
end
