module JoobQUI
  # Service for managing dead jobs (retry, delete operations)
  #
  # This service provides functionality to:
  # - Retry jobs that are in the dead letter queue by moving them back to processing
  # - Delete jobs from the dead letter queue
  # - Get detailed information about dead jobs
  class DeadJobService
    def initialize(@store : JoobQ::RedisStore = JoobQ.store.as(JoobQ::RedisStore))
    end

    # Retry a dead job by moving it from dead letter queue back to the original queue
    def retry_job(jid : String) : Hash(String, String | Bool)
      begin
        # Find the job in dead letter queue
        job_data = find_job_in_dead_letter(jid)
        return {"success" => false, "error" => "Job not found in dead letter queue"} unless job_data

        # Parse job data to get queue name
        job_json = JSON.parse(job_data)
        queue_name = job_json["queue"].as_s

        # Get the queue instance
        queue = JoobQ.queues[queue_name]?
        return {"success" => false, "error" => "Queue '#{queue_name}' not found"} unless queue

        # Remove job from dead letter queue
        if remove_job_from_dead_letter(jid)
          # Reset job status and retry count for retry
          job_json = job_json.as_h
          job_json["status"] = JSON::Any.new("enqueued")
          job_json["retries"] = JSON::Any.new(0_i64) # Reset retries for fresh attempt
          job_json["error"] = JSON::Any.new(nil) # Clear previous error
          job_json["created_at"] = JSON::Any.new(Time.utc.to_unix) # Update creation time

          # Use JoobQ Queue API to add the job back to the queue
          queue.add(JSON::Any.new(job_json).to_json)

          {"success" => true, "message" => "Job #{jid} retried successfully and moved to queue '#{queue_name}'"}
        else
          {"success" => false, "error" => "Failed to remove job from dead letter queue"}
        end
      rescue ex
        {"success" => false, "error" => "Error retrying job: #{ex.message}"}
      end
    end

    # Delete a job from dead letter queue
    def delete_job(jid : String) : Hash(String, String | Bool)
      begin
        # Find the job in dead letter queue
        job_data = find_job_in_dead_letter(jid)
        return {"success" => false, "error" => "Job not found in dead letter queue"} unless job_data

        # Remove job from dead letter queue
        if remove_job_from_dead_letter(jid)
          {"success" => true, "message" => "Job #{jid} deleted successfully from dead letter queue"}
        else
          {"success" => false, "error" => "Failed to remove job from dead letter queue"}
        end
      rescue ex
        {"success" => false, "error" => "Error deleting job: #{ex.message}"}
      end
    end

    # Get detailed information about a dead job
    def get_job_details(jid : String) : Hash(String, JSON::Any)?
      job_data = find_job_in_dead_letter(jid)
      return nil unless job_data

      begin
        parsed = JSON.parse(job_data)
        {
          "jid"      => JSON::Any.new(parsed["jid"]?.try(&.as_s) || jid),
          "queue"    => JSON::Any.new(parsed["queue"]?.try(&.as_s) || "unknown"),
          "status"   => JSON::Any.new(parsed["status"]?.try(&.as_s) || "dead"),
          "retries"  => JSON::Any.new(parsed["retries"]?.try(&.as_i64) || 0_i64),
          "expires"  => JSON::Any.new(parsed["expires"]?.try(&.as_i64) || 0_i64),
          "error"    => parsed["error"]? || JSON::Any.new(nil),
          "created_at" => parsed["created_at"]? || JSON::Any.new(0_i64),
          "raw_data" => JSON::Any.new(job_data),
        }
      rescue JSON::Error
        {
          "jid"      => JSON::Any.new(jid),
          "queue"    => JSON::Any.new("unknown"),
          "status"   => JSON::Any.new("corrupted"),
          "error"    => JSON::Any.new("Invalid JSON data"),
          "raw_data" => JSON::Any.new(job_data),
        }
      end
    end

    private def find_job_in_dead_letter(jid : String) : String?
      search_sorted_set_for_jid("joobq:dead_letter", jid)
    end

    private def remove_job_from_dead_letter(jid : String) : Bool
      begin
        # Find the job data first
        job_data = find_job_in_dead_letter(jid)
        return false unless job_data

        # Remove the actual job JSON data from dead letter queue using Redis ZREM
        removed_count = @store.redis.zrem("joobq:dead_letter", job_data)

        if removed_count > 0
          Log.info { "Successfully removed job #{jid} from dead letter queue" }
          true
        else
          Log.warn { "Job #{jid} not found in dead letter queue for removal" }
          false
        end
      rescue ex
        Log.error { "Failed to remove job #{jid} from dead letter queue: #{ex.message}" }
        false
      end
    end

    private def search_sorted_set_for_jid(set_name : String, jid : String) : String?
      begin
        # Get all jobs from the sorted set and find the one with matching JID
        jobs = @store.redis.zrange(set_name, 0, -1)
        jobs.each do |job_json|
          begin
            job_data = JSON.parse(job_json.to_s)
            if job_data["jid"]?.try(&.as_s) == jid
              return job_json.to_s
            end
          rescue JSON::Error
            # Skip invalid JSON entries
            next
          end
        end
        nil
      rescue ex
        Log.error { "Error searching sorted set #{set_name} for job #{jid}: #{ex.message}" }
        nil
      end
    end
  end
end
