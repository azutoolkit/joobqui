require "./admin_body"

module JoobQUI::Api::Endpoints::Alerts
  struct CreateRequest
    include Contract
    AdminBody.fields name, metric, operator, severity, threshold, duration_seconds, description, queue
  end

  struct ToggleRequest
    include Contract
    AdminBody.fields enabled
  end
end
