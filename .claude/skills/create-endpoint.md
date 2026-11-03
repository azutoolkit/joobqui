# Create Endpoint Skill

Add a call to the JoobQUI API (`/api/v1`) and, if the console needs it, to the console.

## Usage

```
/create-endpoint <resource> <action> [options]
```

## Steps

### 1. Gather Information

Determine:
- **Resource** (e.g., "queues", "workers") and whether it already has a class in `src/services/api/resources/` and endpoints in `src/endpoints/api/`
- **Method and path** (`get`, `post`, `put` or `delete`; paths are relative to `/api/v1`, with `:param` segments)
- **Who may call it**: the least role (`viewer` is the default for a `get`, `operator` for a `post`, `put` or `delete`, `admin` for access management, the audit log, channels and personal data), or public (only the routes in `Api::Handler::PUBLIC` are)
- **Does it change state?** Then it is audited: decide the action name (`noun.verb`) and whether it is critical (changes who has access or what protects it)
- **Body, query and params**, and the response shape
- **Failures**: which `Api::Error` subclass each one raises

### 2. Add the Endpoint and Register It on the Resource

Create or update `src/endpoints/api/{resource}_endpoints.cr` and register it in `src/services/api/resources/{resource}.cr`:

```crystal
module JoobQUI::Api::Endpoints::Workers
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::Items(JoobQ::WorkerInfo)))
    include Served

    get "/workers"
    summary "List the registered worker processes"

    def initialize(@workers : -> Array(JoobQ::WorkerInfo))
    end

    def call : Azu::Response::Json(Views::Items(JoobQ::WorkerInfo))
      Azu::Response::Json.new(Views::Items(JoobQ::WorkerInfo).new(@workers.call))
    end
  end
end

# in src/services/api/resources/workers.cr:
router.endpoint(Endpoints::Workers::ListEndpoint.new(@workers), prefix: Handler::PREFIX)
```

Every route needs a `summary` (`spec/api/openapi_spec.cr` fails without it) and `require_role` when the default verb role (`viewer` for `get`, `operator` for write verbs) does not apply.

For a new resource class, instantiate it in `Api::Server#initialize` (`src/services/api/server.cr`) and call `.routes(router)`.

### 3. Shape the Request and Response

- Request bodies are structs in `src/requests/api/` that `include Api::Contract` (`src/requests/contract.cr`), or `NoInput` (`src/requests/no_input.cr`) when there is no body.
- Wire shapes are `JSON::Serializable` records in `src/responses/api/` (mirroring `frontend/types/`). Return `Api::Json(T).new(...)` or `Azu::Response::Empty.new(204)`. Lists are `Views::Items(T)`, or `Views::Page(T)` with a cursor from `Cursor.page` (`src/services/api/pagination.cr`).

### 4. Validate and Fail

```crystal
limit = api.int("limit", 50)                           # clamped to 1..200
raise NotFound.new("No such queue: #{name}") unless known?(name)
```

Errors: `Invalid` (422), `Unauthenticated` (401), `Forbidden` (403, with a code), `NotFound` (404), `Conflict` (409), `PayloadTooLarge` (413), `TooManyRequests` (429), `Unavailable` (503), or `Error.new(status, code, message)`.

### 4b. Audit a State Change

```crystal
note = api.audit("widget.create", Api.clean(name, 120), "detail without secrets", critical: false)
note.detail = "id #{widget.id}" # once it is known
```

Call it early so a failure is recorded too. `critical: true` writes a `pending` row first and refuses with 503 if it cannot. Never put a body, password, token, code or URL in it. A route that changes users or tokens also starts with `Api.refuse_env_token_admin(api.principal)`.

### 5. Keep the Console in Step

- `frontend/docs/api-contract.md`: the new line
- `frontend/services/api/contract.ts`, `liveDriver.ts` and `mockDriver.ts` (and `frontend/types/` for the payload)
- A feature flag in `Api::FEATURES` (`src/services/api/server.cr`) if the console should detect support through `GET /capabilities`
- A row for the role in the "Roles" section of `docs/api-contract.md`, and a page or control that is disabled for roles that cannot use it (`useRole()`)

### 6. Spec and Verify

Add a spec in `spec/api/` using `ApiSpec.get` / `ApiSpec.post` (`spec/api/route_support.cr`; `AccessSpec` in `spec/api/access_support.cr` for roles, audit rows and users): a lower role gets `403 forbidden_role`, a failure is `4xx` with the right code, and a state change writes its audit row. `spec/api/openapi_spec.cr` checks the summary and role of every route. Then run it against a throwaway Redis (the specs flush it):

```bash
JOOBQ_ENV=test REDIS_PORT=6391 DATABASE_URL=postgres://postgres@localhost:5432/joobqui_test \
  SESSION_SECRET=spec-only-secret-0123456789abcdef0123456789abcdef crystal spec spec/api/workers_spec.cr
```
