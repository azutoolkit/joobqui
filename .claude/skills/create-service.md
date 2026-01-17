# Create Service Skill

Create a new service class following JoobQUI patterns.

## Usage

```
/create-service <name> [--base]
```

## Steps

### 1. Determine Service Type

- **With BaseService**: For services needing Redis, pagination, or standardized error handling
- **Standalone**: For simpler services with custom error classes

### 2. Create Service File

#### With BaseService

Create `src/services/{name}_service.cr`:

```crystal
module JoobQUI
  class {Name}Service < BaseService
    def operation_name(param : Type) : Hash(String, String | Bool)
      execute_operation("operation_name") do
        # Validate
        if error = validate_something(param)
          return error
        end

        # Execute business logic
        result = perform_operation(param)

        success_response("Operation completed: #{result}")
      end
    end

    private def validate_something(param : Type) : Hash(String, String | Bool)?
      # Return nil if valid, failure_response if invalid
      nil
    end

    private def perform_operation(param : Type)
      # Business logic implementation
    end
  end
end
```

#### Standalone Service

```crystal
module JoobQUI
  class {Name}Service
    class Error < Exception; end

    def initialize
    end

    def operation(param : Type) : ResultType
      # Business logic
    rescue ex
      raise Error.new("Operation failed: #{ex.message}")
    end
  end
end
```

### 3. Use in Endpoints

```crystal
class Resource::Action
  include Endpoint(Request, Response)
  get "/path"

  @service : {Name}Service

  def initialize
    @service = {Name}Service.new
  end

  def call : Response
    result = @service.operation(param)
    # Handle result
  end
end
```

## BaseService Methods Reference

### Response Helpers

```crystal
success_response("Message")      # {"success" => true, "message" => "..."}
failure_response("Error")        # {"success" => false, "error" => "..."}
```

### Redis Operations

```crystal
redis_store                              # Get JoobQ::RedisStore
with_redis_connection("op") { |conn| }   # Execute with pooled connection
```

### JSON Helpers

```crystal
safe_json_parse(json_string)     # Returns JSON::Any? (nil on error)
extract_jid(job_data)            # Extract JID from job JSON
extract_queue_name(job_data)     # Extract queue from job JSON
```

### Queue Operations

```crystal
find_queue(name)                 # Find JoobQ queue
validate_queue(name)             # Returns failure_response if not found
```

### Pagination

```crystal
build_pagination_response(page, size, total)
calculate_pagination_bounds(page, size, total)
normalize_pagination_params(page, size)
```

## Example: Complete Service

```crystal
module JoobQUI
  class ReportService < BaseService
    def generate(name : String, params : Hash) : Hash(String, String | Bool)
      execute_operation("generate_report") do
        # Validate inputs
        return failure_response("Name required") if name.blank?

        # Generate report
        report_id = create_report(name, params)

        success_response("Report #{report_id} generated")
      end
    end

    def get_report(id : String) : Hash(String, JSON::Any)?
      execute_operation("get_report") do
        data = fetch_report_data(id)
        return failure_response("Not found") unless data

        {
          "success" => JSON::Any.new(true),
          "report"  => JSON::Any.new(data),
        }
      end
    end

    private def create_report(name, params)
      # Implementation
      "report_123"
    end

    private def fetch_report_data(id)
      # Implementation
    end
  end
end
```
