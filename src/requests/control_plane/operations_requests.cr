require "azu"

module JoobQUI::ControlPlane
  struct TenantOperationsRequest
    include Azu::Request
  end

  struct RedriveRequest
    include Azu::Request
  end
end
