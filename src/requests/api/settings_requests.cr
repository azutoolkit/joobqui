module JoobQUI::Api::Endpoints::ServerSettings
  # `{values: {NAME: value | null}, confirm?: true}`: null puts a setting back to its default; `confirm` is needed to
  # change `DATABASE_URL`.
  struct UpdateRequest
    include Contract
    AdminBody.fields values, confirm
  end

  # `{values?: {NAME: value}, to?: "address"}`: unsaved values to try; `to` is where the test mail goes.
  struct TestRequest
    include Contract
    AdminBody.fields values, to
  end

  struct DisconnectRequest
    include Contract
    AdminBody.fields force
  end

  # The `values` object of a body, empty when absent.
  def self.values(value : JSON::Any?) : Hash(String, JSON::Any)
    return {} of String => JSON::Any if value.nil? || value.raw.nil?
    value.as_h? || raise Invalid.new("values must be an object of setting names")
  end
end
