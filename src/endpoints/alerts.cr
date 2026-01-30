module JoobQUI
  class Alerts::Index
    include Endpoint(Request, IndexPage)
    get "/alerts"

    def call : IndexPage
      session = JoobQUI.session.current_session
      unless session.authenticated?
        redirect to: "/sessions/new?redirect_to=/alerts", status: 302
        return IndexPage.new
      end

      flash_success = params["success"]? || ""
      flash_error = params["error"]? || ""
      IndexPage.new(flash_success, flash_error)
    end
  end

  class Alerts::Create
    include Endpoint(Alerts::CreateRequest, Response)
    post "/alerts"

    def call : Response
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return redirect to: "/sessions/new?redirect_to=/alerts", status: 302
      end

      service = AlertService.new
      result = service.create_rule(
        name: create_request.name,
        metric: create_request.metric,
        operator: create_request.operator,
        threshold: create_request.threshold.to_f64,
        severity: create_request.severity,
        duration_seconds: (create_request.duration.to_i? || 0),
        queue: create_request.queue,
        description: create_request.description,
      )

      if result["success"]
        redirect to: "/alerts?success=created", status: 302
      else
        redirect to: "/alerts?error=create_failed", status: 302
      end
    rescue ex
      Log.error { "Alert rule creation failed: #{ex.message}" }
      redirect to: "/alerts?error=create_failed", status: 302
    end
  end

  class Alerts::Toggle
    include Endpoint(Request, JsonResponse)
    post "/alerts/:rule_id/toggle"

    def call : JsonResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return JsonResponse.new(401, {error: "Unauthorized"}.to_json)
      end

      rule_id = params["rule_id"]
      enabled = params["enabled"]? == "true"

      service = AlertService.new
      result = service.toggle_rule(rule_id, enabled)

      if result["success"]
        JsonResponse.new(200, {success: true, message: result["message"]}.to_json)
      else
        JsonResponse.new(400, {success: false, error: result["error"]}.to_json)
      end
    rescue ex
      Log.error { "Alert toggle failed: #{ex.message}" }
      JsonResponse.new(500, {success: false, error: "Internal error"}.to_json)
    end
  end

  class Alerts::Delete
    include Endpoint(Request, JsonResponse)
    delete "/alerts/:rule_id"

    def call : JsonResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return JsonResponse.new(401, {error: "Unauthorized"}.to_json)
      end

      rule_id = params["rule_id"]

      service = AlertService.new
      result = service.delete_rule(rule_id)

      if result["success"]
        JsonResponse.new(200, {success: true, message: result["message"]}.to_json)
      else
        JsonResponse.new(400, {success: false, error: result["error"]}.to_json)
      end
    rescue ex
      Log.error { "Alert delete failed: #{ex.message}" }
      JsonResponse.new(500, {success: false, error: "Internal error"}.to_json)
    end
  end

  class Alerts::Acknowledge
    include Endpoint(Request, JsonResponse)
    post "/alerts/:alert_id/acknowledge"

    def call : JsonResponse
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return JsonResponse.new(401, {error: "Unauthorized"}.to_json)
      end

      alert_id = params["alert_id"]
      username = session.username || "unknown"

      service = AlertService.new
      result = service.acknowledge_alert(alert_id, username)

      if result["success"]
        JsonResponse.new(200, {success: true, message: result["message"]}.to_json)
      else
        JsonResponse.new(400, {success: false, error: result["error"]}.to_json)
      end
    rescue ex
      Log.error { "Alert acknowledge failed: #{ex.message}" }
      JsonResponse.new(500, {success: false, error: "Internal error"}.to_json)
    end
  end
end
