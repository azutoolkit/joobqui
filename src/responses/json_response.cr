module JoobQUI
  # Shared JSON response class for API endpoints
  # Sets proper Content-Type header for JSON responses
  class JsonResponse
    include Azu::Response

    def initialize(@status : Int32, @json_data : String)
    end

    # Required by Azu::Response abstract method
    def render
      @json_data
    end

    # Override to set proper status code and Content-Type header
    def render(context : HTTP::Server::Context)
      context.response.status_code = @status
      context.response.content_type = "application/json"
      @json_data
    end
  end
end
