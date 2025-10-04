module JoobQUI
  # Service for managing queue operations (stop, clear, retry, delete)
  #
  # This service provides functionality to:
  # - Stop a queue (stops all workers for the queue)
  # - Clear a queue (removes all jobs from the queue)
  # - Retry a specific job in the queue
  # - Delete a specific job from the queue
  #
  # All operations use the JoobQ Queue API for proper job management.
  class QueueService
    def initialize
    end

    # Stop a queue by stopping all its workers
    def stop_queue(queue_name : String) : Hash(String, String | Bool)
      begin
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        queue.stop!

        {"success" => true, "message" => "Queue '#{queue_name}' stopped successfully"}
      rescue ex
        {"success" => false, "error" => "Error stopping queue: #{ex.message}"}
      end
    end

    # Clear all jobs from a queue
    def clear_queue(queue_name : String) : Hash(String, String | Bool)
      begin
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        queue.clear

        {"success" => true, "message" => "Queue '#{queue_name}' cleared successfully"}
      rescue ex
        {"success" => false, "error" => "Error clearing queue: #{ex.message}"}
      end
    end

    # Retry a specific job by JID
    def retry_job(queue_name : String, jid : String) : Hash(String, String | Bool)
      begin
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        # Find the job in the queue
        job_data = find_job_in_queue(queue_name, jid)
        return {"success" => false, "error" => "Job '#{jid}' not found in queue"} unless job_data

        # Use the queue's retry method
        queue.retry(job_data)

        {"success" => true, "message" => "Job '#{jid}' retried successfully"}
      rescue ex
        {"success" => false, "error" => "Error retrying job: #{ex.message}"}
      end
    end

    # Delete a specific job by JID
    def delete_job(queue_name : String, jid : String) : Hash(String, String | Bool)
      begin
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        # Find the job in the queue
        job_data = find_job_in_queue(queue_name, jid)
        return {"success" => false, "error" => "Job '#{jid}' not found in queue"} unless job_data

        # Use the queue's delete_job method
        queue.delete_job(job_data)

        {"success" => true, "message" => "Job '#{jid}' deleted successfully"}
      rescue ex
        {"success" => false, "error" => "Error deleting job: #{ex.message}"}
      end
    end

    # Start a queue (restart workers)
    def start_queue(queue_name : String) : Hash(String, String | Bool)
      begin
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        queue.start

        {"success" => true, "message" => "Queue '#{queue_name}' started successfully"}
      rescue ex
        {"success" => false, "error" => "Error starting queue: #{ex.message}"}
      end
    end

    private def find_job_in_queue(queue_name : String, jid : String) : String?
      # Get all jobs in the queue
      jobs = JoobQ.store.list_jobs(queue_name)

      # Find the job with matching JID
      jobs.find do |job_data|
        begin
          job_json = JSON.parse(job_data)
          job_json["jid"]?.try(&.as_s) == jid
        rescue
          false
        end
      end
    end
  end
end
