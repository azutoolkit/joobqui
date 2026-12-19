module JoobQUI::Api::Endpoints::ServerSettings
  alias Listing = Json(Views::SettingsList)

  # Every route here is for an admin in a console session: an API token, even an environment admin token allowed to
  # manage access, gets `403 session_required`.
  macro session_only
    def precheck(context : HTTP::Server::Context) : Nil
      Resources::ServerSettings.require_console_session(context.joobqui_api_request.not_nil!.principal)
    end
  end

  # `GET /api/v1/settings`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Listing)
    include Served

    get "/settings"
    require_role :admin
    summary "List the server's settings: where each value comes from, and what waits for a restart"
    description "Secret values are never returned, only whether they are set. A setting the environment sets is locked."

    def initialize(@settings : Resources::ServerSettings)
    end

    ServerSettings.session_only

    def call : Listing
      header "Cache-Control", "no-store"
      Listing.new(@settings.list)
    end
  end

  # `PUT /api/v1/settings`: `{values: {NAME: value | null}}`.
  struct UpdateEndpoint
    include Azu::Endpoint(UpdateRequest, Listing)
    include Served

    put "/settings"
    require_role :admin
    summary "Change settings (a partial update; connections are tested before they are saved)"
    description "422 invalid_settings names each field that cannot be saved in details.fields; nothing is saved then. A DATABASE_URL change needs confirm: true."

    def initialize(@settings : Resources::ServerSettings)
    end

    ServerSettings.session_only

    def call : Listing
      header "Cache-Control", "no-store"
      body = update_request
      Listing.new(@settings.update(api, ServerSettings.values(body.values), body.confirm.try(&.as_bool?) || false))
    end
  end

  # `POST /api/v1/settings/test/:kind`, kind `redis`, `postgres` or `smtp`.
  struct TestEndpoint
    include Azu::Endpoint(TestRequest, Json(Views::SettingTest))
    include Served

    post "/settings/test/:kind"
    require_role :admin
    summary "Test the Redis, PostgreSQL or SMTP connection with the given values, without saving them"
    description "Gives up after 5 seconds. A failed test is ok: false, not an error; the message never holds a password."

    def initialize(@settings : Resources::ServerSettings)
    end

    ServerSettings.session_only

    def call : Json(Views::SettingTest)
      body = test_request
      to = body.to.try(&.as_s?)
      Json(Views::SettingTest).new(@settings.test(api, params["kind"], ServerSettings.values(body.values), to))
    end
  end

  # `POST /api/v1/settings/restart`
  struct RestartEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Restarting))
    include Served

    post "/settings/restart"
    require_role :admin
    summary "Restart this instance to apply the saved settings (a graceful stop, then a fresh start)"
    success_status 202

    def initialize(@settings : Resources::ServerSettings)
    end

    ServerSettings.session_only

    def call : Json(Views::Restarting)
      Json(Views::Restarting).new(@settings.restart(api), 202)
    end
  end
end
