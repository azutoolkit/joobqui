require "../../utils/cron_parser"

module JoobQUI
  class Scheduler::IndexPage
    include Response
    include Templates::Renderable

    @recurring_jobs = {} of String => Hash(String, String)
    @cron_jobs = {} of String => Hash(String, String)
    @all_schedules = [] of Hash(String, String)

    def initialize
      merge_schedules_jobs
      build_schedule_list
    end

    def render
      view data: {
        recurring_jobs: @recurring_jobs,
        cron_jobs:      @cron_jobs,
        all_schedules:  @all_schedules,
      }
    end

    def merge_schedules_jobs
      JoobQ.config.schedulers.each do |scheduler|
        scheduler.recurring_scheduler.jobs.each do |key, recurring_job|
          @recurring_jobs[key] = recurring_job.to_h
        end

        scheduler.cron_scheduler.jobs.each do |key, cron_job|
          @cron_jobs[key] = cron_job.to_h
        end
      end
    end

    private def build_schedule_list
      # Add recurring jobs
      @recurring_jobs.each do |name, job|
        @all_schedules << {
          "name"        => name,
          "type"        => "recurring",
          "schedule"    => job["interval"],
          "description" => "Every #{job["interval"]}",
          "job"         => job["job"],
          "args"        => job["args"],
          "next_run"    => "N/A",
          "timezone"    => "N/A",
        }
      end

      # Add cron jobs
      @cron_jobs.each do |name, job|
        human_readable = CronParser.parse_to_human(job["pattern"])
        @all_schedules << {
          "name"        => name,
          "type"        => "cron",
          "schedule"    => job["pattern"],
          "description" => human_readable,
          "job"         => "Block",
          "args"        => "N/A",
          "next_run"    => job["next_run"],
          "timezone"    => job["timezone"],
        }
      end
    end
  end
end
