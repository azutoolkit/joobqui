require "./admin_body"

module JoobQUI::Api::Endpoints::Accounts
  # `{email, username, password, invite}`: a field that is not text is a missing one, as sign-up has always read them.
  struct CreateRequest
    include Contract
    AdminBody.fields email, username, password, invite
  end
end
