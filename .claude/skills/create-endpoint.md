# Create Endpoint Skill

Create a new Azu endpoint with associated request, page, and template files.

## Usage

```
/create-endpoint <resource> <action> [options]
```

## Steps

### 1. Gather Information

Determine:
- **Resource name** (e.g., "reports", "notifications")
- **Action name** (e.g., "index", "show", "create", "destroy")
- **HTTP method and route** (e.g., `get "/reports"`, `post "/reports"`)
- **Response type**: HTML page, JSON, or redirect
- **Request validation needed?**

### 2. Create Endpoint File

Create `src/endpoints/{resource}.cr`:

```crystal
module JoobQUI
  class {Resource}::{Action}
    include Endpoint({RequestType}, {ResponseType})
    {http_method} "{route_path}"

    def call : {ResponseType}
      {ActionPage}.new
    end
  end
end
```

### 3. Create Request File (if needed)

Create `src/requests/{resource}/{action}_request.cr`:

```crystal
module JoobQUI
  class {Resource}::{Action}Request
    include Azu::Request

    getter param_name : String

    validate param_name, message: "Param is required.", presence: true
  end
end
```

### 4. Create Page File

Create `src/pages/{resource}/{action}_page.cr`:

```crystal
module JoobQUI
  class {Resource}::{Action}Page
    include Response
    include Templates::Renderable

    def render
      view data: {
        title: "{Title}",
      }
    end
  end
end
```

### 5. Create Template File

Create `public/templates/joob_qui/{resource}/{action}_page.jinja`:

```jinja
{% extends "layout.jinja" %}
{% block title %}{Title}{% endblock %}
{% block body %}
<div class="container-xxl flex-grow-1 container-p-y">
  <h4 class="py-3 mb-4">{{ title }}</h4>
  <!-- Content -->
</div>
{% endblock %}
```

### 6. Verify

```bash
crystal build src/app.cr -o bin/joobqui && ./bin/joobqui
# Visit http://localhost:8080{route_path}
```

## Examples

### Index Endpoint (List)

```crystal
# src/endpoints/reports.cr
class Reports::Index
  include Endpoint(Request, IndexPage)
  get "/reports"

  def call : IndexPage
    IndexPage.new
  end
end
```

### Show Endpoint (Detail)

```crystal
class Reports::Show
  include Endpoint(ShowRequest, ShowPage)
  get "/reports/:id"

  def call : ShowPage
    ShowPage.new(params["id"])
  end
end
```

### Create Endpoint (Form Submit)

```crystal
class Reports::Create
  include Azu::Endpoint(CreateRequest, Response)
  post "/reports"

  def call : Response
    ReportService.new.create(create_request)
    redirect to: "/reports", status: 302
  rescue e
    redirect to: "/reports/new", status: 302
  end
end
```

### JSON API Endpoint

```crystal
class Reports::Data
  include Endpoint(Request, JsonResponse)
  get "/reports/:id/data"

  def call : JsonResponse
    data = ReportService.new.get_data(params["id"])
    JsonResponse.new(200, data.to_json)
  end
end
```
