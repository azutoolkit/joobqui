module JoobQUI
  # Base service class that provides common functionality for all services
  # Follows Template Method Pattern for common operations
  abstract class BaseService
    # Common error handling for service operations
    protected def handle_service_error(operation : String, ex : Exception) : Hash(String, String | Bool)
      Log.error { "Service operation '#{operation}' failed: #{ex.message}" }
      {"success" => false, "error" => "Error in #{operation}: #{ex.message}"}
    end

    # Common success response
    protected def success_response(message : String) : Hash(String, String | Bool)
      {"success" => true, "message" => message}
    end

    # Common failure response
    protected def failure_response(error : String) : Hash(String, String | Bool)
      {"success" => false, "error" => error}
    end

    # Safe JSON parsing with error handling
    protected def safe_json_parse(json_string : String) : JSON::Any?
      JSON.parse(json_string)
    rescue JSON::Error
      nil
    end

    # Extract JID from job data safely (delegates to shared Validation module)
    protected def extract_jid(job_data : String) : String?
      Validation.extract_jid_from_json(job_data)
    end

    # Extract queue name from job data safely (delegates to shared Validation module)
    protected def extract_queue_name(job_data : String) : String?
      Validation.extract_queue_from_json(job_data)
    end

    # Find queue instance by name
    protected def find_queue(queue_name : String)
      JoobQ.queues[queue_name]?
    end

    # Validate queue exists
    protected def validate_queue(queue_name : String) : Hash(String, String | Bool)?
      return failure_response("Queue '#{queue_name}' not found") unless find_queue(queue_name)
      nil
    end

    # Build job info hash from raw data
    protected def build_job_info(jid : String, job_data : String, status : String = "unknown") : Hash(String, JSON::Any)
      parsed = safe_json_parse(job_data) || JSON::Any.new({} of String => JSON::Any)

      {
        "jid"        => JSON::Any.new(jid),
        "queue"      => JSON::Any.new(parsed["queue"]?.try(&.as_s) || "unknown"),
        "status"     => JSON::Any.new(status),
        "retries"    => JSON::Any.new(parsed["retries"]?.try(&.as_i64) || 0_i64),
        "expires"    => JSON::Any.new(parsed["expires"]?.try(&.as_i64) || 0_i64),
        "created_at" => JSON::Any.new(parsed["created_at"]?.try(&.as_i64) || 0_i64),
        "error"      => parsed["error"]? || JSON::Any.new(nil),
        "raw_data"   => JSON::Any.new(job_data),
      }
    end

    # Get Redis store instance with optimized connection handling
    protected def redis_store : JoobQ::RedisStore
      JoobQ.store.as(JoobQ::RedisStore)
    end

    # Execute Redis operation with connection pool optimization
    protected def with_redis_connection(operation_name : String, &block)
      RedisConnectionService.with_optimized_connection(operation_name, &block)
    end

    # Template Method: Execute operation with standardized error handling
    protected def execute_operation(operation_name : String, &block) : Hash(String, String | Bool)
      begin
        yield
      rescue ex
        handle_service_error(operation_name, ex)
      end
    end

    # Build pagination response
    protected def build_pagination_response(
      current_page : Int32,
      page_size : Int32,
      total_items : Int32,
    ) : Hash(String, JSON::Any)
      total_pages = (total_items.to_f / page_size).ceil.to_i

      {
        "current_page"      => JSON::Any.new(current_page.to_i64),
        "page_size"         => JSON::Any.new(page_size.to_i64),
        "total_items"       => JSON::Any.new(total_items.to_i64),
        "total_pages"       => JSON::Any.new(total_pages.to_i64),
        "has_next_page"     => JSON::Any.new(current_page < total_pages),
        "has_previous_page" => JSON::Any.new(current_page > 1),
        "next_page"         => JSON::Any.new(current_page < total_pages ? (current_page + 1).to_i64 : nil),
        "previous_page"     => JSON::Any.new(current_page > 1 ? (current_page - 1).to_i64 : nil),
      }
    end

    # Calculate pagination bounds
    protected def calculate_pagination_bounds(page : Int32, page_size : Int32, total : Int32) : {Int32, Int32}
      start_index = (page - 1) * page_size
      end_index = Math.min(start_index + page_size - 1, total - 1)
      {start_index, end_index}
    end

    # Validate and normalize pagination parameters
    protected def normalize_pagination_params(page : Int32, page_size : Int32, max_page_size : Int32 = 200) : {Int32, Int32}
      normalized_page = Math.max(page, 1)
      normalized_size = Math.max(Math.min(page_size, max_page_size), 1)
      {normalized_page, normalized_size}
    end
  end
end
