module JoobQUI::Api::Endpoints::Telemetry
  alias Page = Api::Json(Views::Telemetry)

  # `GET /api/v1/telemetry/summary?window=15m&queue=name`
  struct SummaryEndpoint
    include Azu::Endpoint(NoInput, Page)
    include Served

    get "/telemetry/summary"
    summary "Headline numbers, throughput and latency percentiles"

    def initialize(@telemetry : Resources::Telemetry)
    end

    def call : Page
      Page.new(@telemetry.summary(api.text("window") || "15m", api.text("queue")))
    end
  end
end
