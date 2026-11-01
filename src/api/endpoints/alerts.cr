module JoobQUI::Api::Endpoints::Alerts
  alias AlertList = Json(Views::Items(Views::Alert))
  alias Rule = Json(Views::AlertRule)

  # `GET /api/v1/alerts`
  struct OverviewEndpoint
    include Azu::Endpoint(NoInput, Json(Views::AlertOverview))
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : Json(Views::AlertOverview)
      Json(Views::AlertOverview).new(@alerts.overview)
    end
  end

  # `GET /api/v1/alerts/active`
  struct ActiveEndpoint
    include Azu::Endpoint(NoInput, AlertList)
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : AlertList
      AlertList.new(Views::Items(Views::Alert).new(@alerts.active))
    end
  end

  # `GET /api/v1/alerts/history`
  struct HistoryEndpoint
    include Azu::Endpoint(NoInput, AlertList)
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : AlertList
      AlertList.new(Views::Items(Views::Alert).new(@alerts.recent(api.int("limit", 50, 200))))
    end
  end

  # `GET /api/v1/alerts/options`
  struct OptionsEndpoint
    include Azu::Endpoint(NoInput, Json(Views::AlertOptions))
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : Json(Views::AlertOptions)
      Json(Views::AlertOptions).new(@alerts.options)
    end
  end

  # `GET /api/v1/alerts/rules`
  struct RulesEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Items(Views::AlertRule)))
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : Json(Views::Items(Views::AlertRule))
      Json(Views::Items(Views::AlertRule)).new(Views::Items(Views::AlertRule).new(@alerts.rules))
    end
  end

  struct CreateRequest
    include Contract
    AdminBody.fields name, metric, operator, severity, threshold, duration_seconds, description, queue
  end

  # `POST /api/v1/alerts/rules`
  struct CreateEndpoint
    include Azu::Endpoint(CreateRequest, Rule)
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    # The limit comes before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      @alerts.room!
    end

    def call : Rule
      Rule.new(@alerts.create(api, create_request.object), 201)
    end
  end

  struct ToggleRequest
    include Contract
    AdminBody.fields enabled
  end

  # `PUT /api/v1/alerts/rules/:id`
  struct ToggleEndpoint
    include Azu::Endpoint(ToggleRequest, Rule)
    include Served

    @rule : JoobQPro::Alerting::AlertRule? = nil

    def initialize(@alerts : Resources::Alerts)
    end

    # The rule comes before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      @rule = @alerts.find_rule(context.request.path_params["id"])
    end

    def call : Rule
      rule = @rule || raise "not prechecked"
      Rule.new(@alerts.toggle(api, rule, toggle_request.enabled.try(&.as_bool?)))
    end
  end

  # `DELETE /api/v1/alerts/rules/:id`
  struct DeleteEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : Azu::Response::Empty
      @alerts.delete(api, @alerts.find_rule(params["id"]))
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/alerts/:id/acknowledge`
  struct AcknowledgeEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Alert))
    include Served

    def initialize(@alerts : Resources::Alerts)
    end

    def call : Json(Views::Alert)
      Json(Views::Alert).new(@alerts.acknowledge(api, params["id"]))
    end
  end
end
