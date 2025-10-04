require "../../utils/cron_parser"

module JoobQUI
  class Scheduler::ShowPage
    include Response
    include Templates::Renderable

    @schedule_name : String
    @schedule_data : Hash(String, String)?

    def initialize(@schedule_name : String)
      @schedule_data = find_schedule_data
    end

    def render
      if @schedule_data
        view data: {
          schedule:       @schedule_data.not_nil!,
          human_readable: human_readable_description,
        }
      else
        # Redirect to scheduler index if schedule not found
        redirect_to "/scheduler"
      end
    end

    private def find_schedule_data
      # Search in recurring jobs
      JoobQ.config.schedulers.each do |scheduler|
        scheduler.recurring_scheduler.jobs.each do |key, recurring_job|
          if key == @schedule_name
            job_data = recurring_job.to_h
            return {
              "name"        => key,
              "type"        => "recurring",
              "schedule"    => job_data["interval"],
              "description" => "Every #{job_data["interval"]}",
              "job"         => job_data["job"],
              "args"        => job_data["args"],
              "next_run"    => "N/A",
              "timezone"    => "N/A",
            }
          end
        end

        scheduler.cron_scheduler.jobs.each do |key, cron_job|
          if key == @schedule_name
            job_data = cron_job.to_h
            human_readable = CronParser.parse_to_human(job_data["pattern"])
            return {
              "name"        => key,
              "type"        => "cron",
              "schedule"    => job_data["pattern"],
              "description" => human_readable,
              "job"         => "Block",
              "args"        => "N/A",
              "next_run"    => job_data["next_run"],
              "timezone"    => job_data["timezone"],
            }
          end
        end
      end
      nil
    end

    private def human_readable_description
      return "N/A" unless @schedule_data

      if @schedule_data.not_nil!["type"] == "cron"
        CronParser.parse_to_human(@schedule_data.not_nil!["schedule"])
      else
        @schedule_data.not_nil!["description"]
      end
    end

    private def redirect_to(path : String)
      # Simple redirect implementation
      # In a real implementation, this would use proper HTTP redirect
      raise "Schedule not found"
    end
  end
end
