module JoobQUI
  class JobLookup::ShowPage
    include Response

    def initialize(@jid : String)
    end

    def render
      job_service = JobLookupService.new

      response_data = if job_info = job_service.get_job_info(@jid)
                        {
                          success: true,
                          job:     job_info,
                        }
                      else
                        {
                          success: false,
                          error:   "Job not found",
                          jid:     @jid,
                        }
                      end

      response_data.to_json
    end
  end
end
