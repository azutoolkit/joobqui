require "./admin_body"

module JoobQUI::Api::Endpoints::NotificationChannels
  struct CreateRequest
    include Contract
    AdminBody.fields kind, name, enabled, min_severity, email, url, secret
  end

  struct UpdateRequest
    include Contract
    AdminBody.fields name, enabled, min_severity, email, url, secret, kind
  end
end
