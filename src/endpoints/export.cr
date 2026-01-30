module JoobQUI
  class Export::QueueMetrics
    include Endpoint(Request, DownloadResponse)
    get "/export/queues"

    def call : DownloadResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return DownloadResponse.new("{\"error\":\"Unauthorized\"}", "application/json", "error.json")
      end

      format = params["format"]? || "json"
      service = ExportService.new

      content = service.export_queue_metrics(format)
      timestamp = Time.utc.to_s("%Y%m%d_%H%M%S")
      filename = "joobq_queue_metrics_#{timestamp}.#{service.file_extension(format)}"

      DownloadResponse.new(content, service.content_type(format), filename)
    rescue ex
      Log.error { "Queue metrics export failed: #{ex.message}" }
      DownloadResponse.new("{\"error\":\"Export failed\"}", "application/json", "error.json")
    end
  end

  class Export::GlobalMetrics
    include Endpoint(Request, DownloadResponse)
    get "/export/metrics"

    def call : DownloadResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return DownloadResponse.new("{\"error\":\"Unauthorized\"}", "application/json", "error.json")
      end

      format = params["format"]? || "json"
      service = ExportService.new

      content = service.export_global_metrics(format)
      timestamp = Time.utc.to_s("%Y%m%d_%H%M%S")
      filename = "joobq_global_metrics_#{timestamp}.#{service.file_extension(format)}"

      DownloadResponse.new(content, service.content_type(format), filename)
    rescue ex
      Log.error { "Global metrics export failed: #{ex.message}" }
      DownloadResponse.new("{\"error\":\"Export failed\"}", "application/json", "error.json")
    end
  end

  class Export::Percentiles
    include Endpoint(Request, DownloadResponse)
    get "/export/percentiles"

    def call : DownloadResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return DownloadResponse.new("{\"error\":\"Unauthorized\"}", "application/json", "error.json")
      end

      format = params["format"]? || "json"
      service = ExportService.new

      content = service.export_percentiles(format)
      timestamp = Time.utc.to_s("%Y%m%d_%H%M%S")
      filename = "joobq_percentiles_#{timestamp}.#{service.file_extension(format)}"

      DownloadResponse.new(content, service.content_type(format), filename)
    rescue ex
      Log.error { "Percentiles export failed: #{ex.message}" }
      DownloadResponse.new("{\"error\":\"Export failed\"}", "application/json", "error.json")
    end
  end

  class Export::AlertHistory
    include Endpoint(Request, DownloadResponse)
    get "/export/alerts"

    def call : DownloadResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return DownloadResponse.new("{\"error\":\"Unauthorized\"}", "application/json", "error.json")
      end

      format = params["format"]? || "json"
      service = ExportService.new

      content = service.export_alert_history(format)
      timestamp = Time.utc.to_s("%Y%m%d_%H%M%S")
      filename = "joobq_alert_history_#{timestamp}.#{service.file_extension(format)}"

      DownloadResponse.new(content, service.content_type(format), filename)
    rescue ex
      Log.error { "Alert history export failed: #{ex.message}" }
      DownloadResponse.new("{\"error\":\"Export failed\"}", "application/json", "error.json")
    end
  end
end
