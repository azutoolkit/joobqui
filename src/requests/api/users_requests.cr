require "./admin_body"

module JoobQUI::Api::Endpoints::Users
  # `{role}` or `{active}`, as the caller sent them: a key that is present but null counts as sent.
  struct UpdateRequest
    include Contract
    AdminBody.fields role, active
  end
end
