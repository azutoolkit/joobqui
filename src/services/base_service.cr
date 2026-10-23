module JoobQUI
  # What the services share: the `{success, message | error}` answers, and a wrapper that turns an exception into one.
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

    # Executes an operation with standardized error handling
    protected def execute_operation(operation_name : String, &block) : Hash(String, String | Bool)
      yield
    rescue ex
      handle_service_error(operation_name, ex)
    end
  end
end
