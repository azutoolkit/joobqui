require "./admin_body"

module JoobQUI::Api::Endpoints::Recovery
  struct EmailRequest
    include Contract
    AdminBody.fields email
  end

  struct ResetRequest
    include Contract
    AdminBody.fields token, password
  end

  struct VerifyRequest
    include Contract
    AdminBody.fields token
  end
end
