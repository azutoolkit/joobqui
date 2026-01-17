# JoobQUI - Claude Code Configuration

## Project Overview

JoobQUI is a Job Queue Monitoring UI built with Crystal and the Azu web framework. It provides a real-time dashboard for monitoring and managing JoobQ background job queues.

### Tech Stack

| Component | Technology |
|-----------|------------|
| Language | Crystal >= 1.14.0 (currently 1.17.1) |
| Framework | Azu (NOT Kemal or Lucky) |
| ORM | CQL (Crystal Query Language) |
| Database | PostgreSQL |
| Cache/Queue | Redis |
| Templates | Crinja (Jinja2-compatible) |
| Session | azutoolkit/session library |

## Essential Commands

```bash
# Install dependencies
shards install

# Run tests
crystal spec

# Format code
crystal tool format

# Development build
crystal build src/app.cr -o bin/joobqui

# Production build
crystal build src/app.cr --release --static -o bin/joobqui

# Run application
./bin/joobqui

# Docker build
docker build -t joobqui .

# Deploy to Fly.io
fly deploy
```

## Directory Structure

```
src/
├── app.cr              # Entry point - middleware stack configuration
├── joobqui.cr          # Main module - includes Azu, configures router/templates
├── config/             # Configuration files
│   ├── database.cr     # CQL schema definition (JOOBQ_DB)
│   ├── sessions.cr     # Session configuration
│   └── joobq.cr        # JoobQ integration
├── endpoints/          # HTTP route handlers (Azu Endpoint pattern)
├── services/           # Business logic layer (extends BaseService)
├── models/             # CQL model definitions (struct + CQL::Model)
├── repositories/       # Data access layer (Repository pattern)
├── pages/              # View/Page components (Response + Renderable)
├── requests/           # Request validation objects (Azu::Request)
├── utils/              # Utility classes (Pagination, formatters)
└── channels/           # WebSocket channels (Azu::Channel)
config/                 # External YAML configurations
jobs/                   # Background job definitions (JoobQ::Job)
public/templates/       # Crinja templates (.jinja files)
spec/                   # Test files
```

## Architecture Patterns

### 1. Endpoint Pattern (Azu Framework)

Endpoints are HTTP handlers that:
- Include `Azu::Endpoint(RequestType, ResponseType)` or `Endpoint(RequestType, ResponseType)`
- Use route macros: `get`, `post`, `delete`, `put`, `patch`
- Implement `def call : ResponseType`
- Access params via `params["param_name"]`
- Access validated request via auto-generated method (e.g., `create_request`)

```crystal
class Dashboard::Index
  include Endpoint(Request, IndexPage)
  get "/dashboard"

  def call : IndexPage
    IndexPage.new
  end
end
```

### 2. Service Layer Pattern

Services contain business logic and extend `BaseService`:
- Use `success_response(message)` and `failure_response(error)`
- Use `execute_operation(name) { ... }` for standardized error handling
- Access Redis via `redis_store` or `with_redis_connection(name) { ... }`

```crystal
class QueueService < BaseService
  def stop_queue(name : String) : Hash(String, String | Bool)
    execute_operation("stop_queue") do
      # business logic
      success_response("Queue stopped")
    end
  end
end
```

### 3. Repository Pattern

Repositories handle data access with optional strategy pattern:
- `JobRepository` - Central job data access
- `JobStateHandler` - Abstract class with concrete handlers per state

### 4. Page/Response Pattern

Pages render views using Crinja templates:
- Include `Response` and `Templates::Renderable`
- Call `view data: { ... }` to render template with data
- Template path derived from class name

```crystal
class Dashboard::IndexPage
  include Response
  include Templates::Renderable

  def render
    view data: { title: "Dashboard", stats: get_stats }
  end
end
```

### 5. Request Validation Pattern

Requests validate incoming data:
- Include `Azu::Request`
- Define `getter` for each field
- Use `validate field, message: "...", presence: true`

```crystal
class Account::CreateRequest
  include Azu::Request

  getter email : String
  getter password : String

  validate email, message: "Email is required.", presence: true
  validate password, message: "Password is required.", presence: true
end
```

### 6. Model Pattern (CQL)

Models are **structs** (not classes) with CQL integration:

```crystal
struct AccountRecord
  include CQL::Model(Int64)
  db_context schema: JOOBQ_DB, table: :accounts

  property id : Int64?
  property email : String
  property username : String
end
```

## Coding Conventions

### Naming

| Type | Convention | Example |
|------|------------|---------|
| Module namespace | `JoobQUI` | `module JoobQUI` |
| Endpoints | `Resource::Action` | `Dashboard::Index`, `Queues::Show` |
| Services | `ResourceService` | `QueueService`, `AccountService` |
| Pages | `Resource::ActionPage` | `Dashboard::IndexPage` |
| Requests | `Resource::ActionRequest` | `Account::CreateRequest` |
| Models | `ResourceRecord` | `AccountRecord` |

### File Organization

- One class per file (exceptions for related small classes)
- File names match class names in snake_case
- Nested modules use directories: `Account::CreateRequest` -> `requests/account/create_request.cr`

### Response Types

- **HTML pages**: Use Page classes with `Templates::Renderable`
- **JSON APIs**: Create custom response struct including `Azu::Response`
- **Redirects**: Use `redirect to: "/path", status: 302`

### Error Handling

- Services return `Hash(String, String | Bool)` with `success`, `message`/`error` keys
- Use `rescue` blocks to catch and handle exceptions
- Log errors with `Log.error { }` or `JoobQUI.log.error { }`

## Template Conventions

### File Location

Templates in `public/templates/joob_qui/` mirror page class structure:
- `Dashboard::IndexPage` -> `public/templates/joob_qui/dashboard/index_page.jinja`

### Template Structure

```jinja
{% extends "layout.jinja" %}
{% block title %}Page Title{% endblock %}
{% block body %}
  <div class="container">
    <h1>{{ title }}</h1>
    <!-- Page content -->
  </div>
{% endblock %}
{% block pagejs %}
  <!-- Optional: page-specific JavaScript -->
{% endblock %}
```

### Custom Crinja Filters

| Filter | Usage | Description |
|--------|-------|-------------|
| `unix_to_iso8601` | `{{ timestamp \| unix_to_iso8601 }}` | Convert Unix ms to readable date |
| `account_gravatar` | `{{ 0 \| account_gravatar }}` | Get current user's Gravatar URL |
| `account_username` | `{{ 0 \| account_username }}` | Get current user's username |
| `account_email` | `{{ 0 \| account_email }}` | Get current user's email |

## Environment Variables

### Required

| Variable | Description |
|----------|-------------|
| `DATABASE_URL` | PostgreSQL connection string |
| `SESSION_SECRET` | Session encryption secret (long random string) |
| `REDIS_HOST` | Redis server hostname |
| `REDIS_PORT` | Redis server port |

### Optional

| Variable | Default | Description |
|----------|---------|-------------|
| `REDIS_POOL_SIZE` | 500 | Connection pool size |
| `REDIS_POOL_TIMEOUT` | 2.0 | Pool timeout in seconds |
| `PORT` | 8080 | HTTP server port |
| `CRYSTAL_ENV` | development | Environment name |
| `LOG_LEVEL` | INFO | Logging level |

## Common Pitfalls

1. **Always use `struct` for CQL models**, not `class`
2. **Include full module path** when referencing other modules
3. **Request getter names must match form field names exactly**
4. **Template paths are derived from class names** - ensure consistency
5. **Middleware order matters** in `app.cr` - Rescuer first, Session last
6. **Use `URI.decode_www_form`** for URL parameters that may be encoded
7. **Redis connections should use `with_redis_connection`** for pool optimization

## Middleware Stack

The application uses this middleware order (defined in `src/app.cr`):

1. `Handler::Rescuer` - Exception handling (first to catch all errors)
2. `Handler::Logger` - Request logging
3. `JoobQ::APIHandler` - Job queue REST API endpoints
4. `Session::AuthenticationHandler` - Session validation with whitelist
5. `Session::SessionHandler` - Session management (last)

## Key Dependencies

| Shard | Purpose |
|-------|---------|
| azu | Web framework |
| cql | ORM/Database queries |
| session | Session management |
| joobq | Job queue library |
| joobq_pro | Pro monitoring features |
| pg | PostgreSQL driver |
| redis | Redis client |
| crinja | Jinja2 templates |
