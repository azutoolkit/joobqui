module JoobQUI
  class Scheduler::IndexPage
    include Response
    include Templates::Renderable

    @recurring_jobs = {} of String => Hash(String, String)
    @cron_jobs = {} of String => Hash(String, String)

    def initialize
      merge_schedules_jobs
    end

    def render
      view data: {
        recurring_jobs: @recurring_jobs,
        cron_jobs:      @cron_jobs,
      }
    end

    def merge_schedules_jobs
      JoobQ.config.schedulers.each do |schedule|
        schedule.recurring_scheduler.jobs.each do |key, schedule|
          @recurring_jobs[key] = schedule.to_h
        end

        schedule.cron_scheduler.jobs.each do |key, schedule|
          @cron_jobs[key] = schedule.to_h
        end
      end
    end
  end
end
