module JoobQUI
  # Service for managing processing jobs (retry, delete operations)
  #
  # This service provides functionality to:
  # - Retry jobs that are currently being processed using JoobQ Queue API
  # - Delete jobs that are currently being processed using JoobQ Queue API
  #
  # Jobs in processing state are those that have been claimed by workers but haven't completed yet.
  class ProcessingService
    def initialize(@store : JoobQ::RedisStore = JoobQ.store.as(JoobQ::RedisStore))
    end

    # Retry a job by moving it from processing back to the queue using JoobQ Queue API
    def retry_job(jid : String) : Hash(String, String | Bool)
      begin
        # Find the job in processing queues
        job_data = find_job_in_processing(jid)
        return {"success" => false, "error" => "Job not found in processing queues"} unless job_data

        # Parse job data to get queue name
        job_json = JSON.parse(job_data)
        queue_name = job_json["queue"].as_s

        # Get the queue instance
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        # Remove job from processing queue
        if remove_job_from_processing(jid, queue_name)
          # Use JoobQ Queue API to retry the job (this will schedule it with exponential backoff)
          queue.retry(job_data)

          {"success" => true, "message" => "Job #{jid} retried successfully"}
        else
          {"success" => false, "error" => "Failed to remove job from processing queue"}
        end
      rescue ex
        {"success" => false, "error" => "Error retrying job: #{ex.message}"}
      end
    end

    # Delete a job from processing queues using JoobQ Queue API
    def delete_job(jid : String) : Hash(String, String | Bool)
      begin
        # Find the job in processing queues
        job_data = find_job_in_processing(jid)
        return {"success" => false, "error" => "Job not found in processing queues"} unless job_data

        # Parse job data to get queue name
        job_json = JSON.parse(job_data)
        queue_name = job_json["queue"].as_s

        # Get the queue instance
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        # Remove job from processing queue
        if remove_job_from_processing(jid, queue_name)
          # Use JoobQ Queue API to delete the job
          queue.delete_job(job_data)

          {"success" => true, "message" => "Job #{jid} deleted successfully"}
        else
          {"success" => false, "error" => "Failed to remove job from processing queue"}
        end
      rescue ex
        {"success" => false, "error" => "Error deleting job: #{ex.message}"}
      end
    end

    private def find_job_in_processing(jid : String) : String?
      # Get all processing jobs
      processing_jobs = @store.processing_list

      # Find the job with matching JID
      processing_jobs.find do |job_data|
        begin
          job_json = JSON.parse(job_data)
          job_json["jid"]?.try(&.as_s) == jid
        rescue
          false
        end
      end
    end

    private def remove_job_from_processing(jid : String, queue_name : String) : Bool
      processing_queue = "joobq:processing:#{queue_name}"

      # Get all jobs in the processing queue
      jobs_in_processing = @store.redis.lrange(processing_queue, 0, -1)

      # Find the job to remove
      job_to_remove = jobs_in_processing.find do |job_data|
        begin
          job_json = JSON.parse(job_data.as(String))
          job_json["jid"]?.try(&.as_s) == jid
        rescue
          false
        end
      end

      return false unless job_to_remove

      # Remove the job from the processing queue
      @store.redis.lrem(processing_queue, 1, job_to_remove.as(String))
      true
    end
  end
end
