require "./admin_body"

module JoobQUI::Api::Endpoints::TwoFactor
  struct CodeRequest
    include Contract
    AdminBody.fields code
  end

  struct DisableRequest
    include Contract
    AdminBody.fields code, password
  end
end
