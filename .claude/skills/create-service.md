# Create Service Skill

Create a new service class following JoobQUI patterns.

## Usage

```
/create-service <name> [--base]
```

## Steps

### 1. Determine Service Type

- **Standalone** (the pattern of `AccountService`): a plain class with its own `Error`, raising on refusal
- **With BaseService**: only for a service that reports `Hash(String, String | Bool)` results (`EmailService`)

### 2. Create Service File

#### Standalone Service

Create `src/services/{name}_service.cr`:

```crystal
module JoobQUI
  class {Name}Service
    class Error < Exception; end

    def operation(param : Type) : ResultType
      raise Error.new("Reason the caller can show") if refused?(param)

      # Business logic
    end
  end
end
```

#### With BaseService

```crystal
module JoobQUI
  class {Name}Service < BaseService
    def operation_name(param : Type) : Hash(String, String | Bool)
      execute_operation("operation_name") do
        return failure_response("Reason") if param.blank?

        success_response("Operation completed")
      end
    end
  end
end
```

`BaseService` offers exactly these protected helpers: `success_response`, `failure_response`, `handle_service_error` and `execute_operation`.

### 3. Use It From the API

Services are called from `AccountCredentials` (`src/config/api.cr`), which implements `Api::Credentials` for the API resources, from the API's own abstract stores (the database implementations live in `src/services/`, see `.claude/rules/service-patterns.mdc`), and from the command-line tasks (`src/cli.cr`). Turn the service's error into an API error where you call it:

```crystal
def sign_up(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer) : Nil
  AccountService.new.create(email, username, password, role)
rescue ex : AccountService::Error
  raise Api::Invalid.new(ex.message.to_s)
end
```

A service that changes who has access (roles, activation, tokens) must also keep the last active admin (`AccountDirectory` does it under an advisory lock) and end the sessions it makes stale; a state it caches in a process is guarded by `Sync::Mutex`.

`src/services/**` is required by `src/joobqui.cr`, so a new file is picked up without a `require`.

### 4. Redis

Use JoobQ's store: `JoobQ::RedisStore.instance.redis` (a pooled client), as `JoobQUI::SessionRevocations` does. Prefix keys with `joobqui:`. A check-and-set that must be atomic is one Lua script (see `Api::Invites::CLAIM`, `AccountTokens::CLAIM`).

### 5. Spec

Put it in `spec/services/{name}_service_spec.cr`, following `spec/services/account_service_spec.cr`: `pending!("Redis not reachable") unless ApiSpec.redis_up?`, `ApiSpec.reset`, and `JoobQUI.migrate!` if it touches the database. These specs flush Redis and write to the database named by `DATABASE_URL`: use throwaway ones, with `JOOBQ_ENV=test`.

## Example: Real Service Call

```crystal
service = JoobQUI::AccountService.new
begin
  account = service.create("ada@example.com", "ada", "Passw0rd!ada1")
rescue ex : JoobQUI::AccountService::Error
  puts "Not created: #{ex.message}"
end
```
