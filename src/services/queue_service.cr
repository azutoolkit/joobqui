module JoobQUI
  # Service for managing queue operations (stop, clear, retry, delete)
  # Extends BaseService for standardized error handling and logging
  #
  # This service provides functionality to:
  # - Stop a queue (stops all workers for the queue)
  # - Clear a queue (removes all jobs from the queue)
  # - Retry a specific job in the queue
  # - Delete a specific job from the queue
  #
  # All operations use the JoobQ Queue API for proper job management.
  class QueueService < BaseService
    def initialize
    end

    # Stop a queue by stopping all its workers
    def stop_queue(queue_name : String) : Hash(String, String | Bool)
      execute_operation("stop_queue") do
        queue = find_queue(queue_name)
        return failure_response("Queue '#{queue_name}' not found") unless queue

        queue.stop!

        Log.info &.emit("Queue stopped", queue: queue_name)
        success_response("Queue '#{queue_name}' stopped successfully")
      end
    end

    # Clear all jobs from a queue
    def clear_queue(queue_name : String) : Hash(String, String | Bool)
      execute_operation("clear_queue") do
        queue = find_queue(queue_name)
        return failure_response("Queue '#{queue_name}' not found") unless queue

        queue.clear

        Log.info &.emit("Queue cleared", queue: queue_name)
        success_response("Queue '#{queue_name}' cleared successfully")
      end
    end

    # Retry a specific job by JID
    def retry_job(queue_name : String, jid : String) : Hash(String, String | Bool)
      execute_operation("retry_job") do
        queue = find_queue(queue_name)
        return failure_response("Queue '#{queue_name}' not found") unless queue

        # Find the job in the queue
        job_data = find_job_in_queue(queue_name, jid)
        return failure_response("Job '#{jid}' not found in queue") unless job_data

        # Use the queue's retry method
        queue.retry(job_data)

        Log.info &.emit("Job retried", queue: queue_name, jid: jid)
        success_response("Job '#{jid}' retried successfully")
      end
    end

    # Delete a specific job by JID
    def delete_job(queue_name : String, jid : String) : Hash(String, String | Bool)
      execute_operation("delete_job") do
        queue = find_queue(queue_name)
        return failure_response("Queue '#{queue_name}' not found") unless queue

        # Find the job in the queue
        job_data = find_job_in_queue(queue_name, jid)
        return failure_response("Job '#{jid}' not found in queue") unless job_data

        # Use the queue's delete_job method
        queue.delete_job(job_data)

        Log.info &.emit("Job deleted", queue: queue_name, jid: jid)
        success_response("Job '#{jid}' deleted successfully")
      end
    end

    # Start a queue (restart workers)
    def start_queue(queue_name : String) : Hash(String, String | Bool)
      execute_operation("start_queue") do
        queue = find_queue(queue_name)
        return failure_response("Queue '#{queue_name}' not found") unless queue

        queue.start

        Log.info &.emit("Queue started", queue: queue_name)
        success_response("Queue '#{queue_name}' started successfully")
      end
    end

    private def find_job_in_queue(queue_name : String, jid : String) : String?
      # Get all jobs in the queue
      jobs = JoobQ.store.list_jobs(queue_name)

      # Find the job with matching JID using inherited helper
      jobs.find do |job_data|
        extract_jid(job_data) == jid
      end
    end
  end
end
