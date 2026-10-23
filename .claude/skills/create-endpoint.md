# Create Endpoint Skill

Add a call to the JoobQUI API (`/api/v1`) and, if the console needs it, to the console. (Server-rendered pages, request classes, page classes and page templates no longer exist; the only Azu endpoints left are two redirects, and the only template is Azu's error page, `public/templates/error.html`.)

## Usage

```
/create-endpoint <resource> <action> [options]
```

## Steps

### 1. Gather Information

Determine:
- **Resource** (e.g., "queues", "workers") and whether it already has a class in `src/api/resources/`
- **Method and path** (`get`, `post`, `put` or `delete`; paths are relative to `/api/v1`, with `:param` segments)
- **Who may call it**: the least role (`viewer` is the default for a `get`, `operator` for a `post`, `put` or `delete`, `admin` for access management, the audit log, channels and personal data), or public (only the routes in `Api::Handler::PUBLIC` are)
- **Does it change state?** Then it is audited: decide the action name (`noun.verb`) and whether it is critical (changes who has access or what protects it)
- **Body, query and params**, and the response shape
- **Failures**: which `Api::Error` subclass each one raises

### 2. Add the Action to a Resource

Create `src/api/resources/{resource}.cr`, or add a route to the existing class:

```crystal
module JoobQUI::Api::Resources
  class Workers
    def initialize(@workers : -> Array(JoobQ::WorkerInfo))
    end

    def routes(router : Router) : Nil
      router.get("/workers", summary: "List the registered worker processes", returns: OpenApi.of(Views::Items(JoobQ::WorkerInfo))) { |_| Response.ok(Views::Items(JoobQ::WorkerInfo).new(@workers.call)) }
    end
  end
end
```

Every route needs a `summary:` (a spec fails without it) and should say `returns:`, `body:`, `query:`, `status:` and `errors:` where they apply; `role:` is the least role (see `.claude/rules/endpoint-patterns.mdc`).

For a new resource class, create it in `Api::Server#initialize` (`src/api/server.cr`) and call `.routes(router)`; `src/api.cr` already requires `./api/resources/*`.

### 3. Shape the Response

Wire shapes are `JSON::Serializable` records in `src/api/views.cr` (they mirror `frontend/types/`). Return `Response.ok(...)`, `Response.created(...)` or `Response.no_content`. Lists are `Views::Items(T)`, or `Views::Page(T)` with a cursor from `Cursor.page` (`src/api/pagination.cr`).

### 4. Validate and Fail

```crystal
name = req.string("name")                              # 422 "name is required"
limit = req.int("limit", 50)                           # clamped to 1..200
raise NotFound.new("No such queue: #{name}") unless known?(name)
```

Errors: `Invalid` (422), `Unauthenticated` (401), `Forbidden` (403, with a code), `NotFound` (404), `Conflict` (409), `PayloadTooLarge` (413), `TooManyRequests` (429), `Unavailable` (503), or `Error.new(status, code, message)`.

### 4b. Audit a State Change

```crystal
note = req.audit("widget.create", Api.clean(name, 120), "detail without secrets", critical: false)
note.detail = "id #{widget.id}" # once it is known
```

Call it early so a failure is recorded too. `critical: true` writes a `pending` row first and refuses with 503 if it cannot. Never put a body, password, token, code or URL in it. A route that changes users or tokens also starts with `Api.refuse_env_token_admin(req.principal)`.

### 5. Keep the Console in Step

- `frontend/docs/api-contract.md`: the new line
- `frontend/services/api/contract.ts`, `liveDriver.ts` and `mockDriver.ts` (and `frontend/types/` for the payload)
- A feature flag in `Api::FEATURES` (`src/api/server.cr`) if the console should detect support through `GET /capabilities`
- A row for the role in the "Roles" section of `docs/api-contract.md`, and a page or control that is disabled for roles that cannot use it (`useRole()`)

### 6. Spec and Verify

Add a spec in `spec/api/` using `ApiSpec.get` / `ApiSpec.post` (`spec/api/support.cr`; `AccessSpec` in `spec/api/access_support.cr` for roles, audit rows and users): a lower role gets `403 forbidden_role`, a failure is `4xx` with the right code, and a state change writes its audit row. `spec/api/openapi_spec.cr` already checks the summary and role of every route. Then run it against a throwaway Redis (the specs flush it):

```bash
JOOBQ_ENV=test REDIS_PORT=6391 DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test \
  SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef crystal spec spec/api/workers_spec.cr
```

### Redirect Endpoints

For a redirect only (like `GET /` and `GET /accounts/new`), create an Azu endpoint in `src/endpoints/`:

```crystal
module JoobQUI
  class Main::Index
    include Azu::Endpoint(Request, Response)
    get "/"

    def call : Response
      redirect to: "/ui/", status: 302
    end
  end
end
```

A path that a signed-out visitor must reach also has to be in `SESSION_WHITELIST_REGEX` (`src/joobqui.cr`).
