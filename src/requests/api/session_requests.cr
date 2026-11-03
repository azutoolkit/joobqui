require "./admin_body"

module JoobQUI::Api::Endpoints::Session
  # `{user, password}`, read as sign-in has always read them: a field that is not text is a missing one.
  struct SignInRequest
    include Contract
    AdminBody.fields user, password
  end

  struct FinishMfaRequest
    include Contract
    AdminBody.fields challenge, code
  end
end
