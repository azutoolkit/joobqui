module JoobQUI
  # Allowed redirect paths to prevent open redirect attacks
  ALLOWED_REDIRECT_PATHS = ["/dashboard", "/account", "/queues", "/processing",
                            "/delayed", "/retries", "/dead", "/scheduler",
                            "/logs", "/job_lookup"]

  # Validates redirect URL to prevent open redirect attacks
  # Only allows relative paths starting with / that are in the whitelist
  private def self.safe_redirect_url(url : String?) : String
    return "/dashboard" if url.nil? || url.empty?
    return "/dashboard" unless url.starts_with?("/")
    return "/dashboard" if url.starts_with?("//")
    return "/dashboard" if url.includes?("://")

    # Extract path without query string
    path = url.split("?").first

    # Check if path starts with any allowed path
    if ALLOWED_REDIRECT_PATHS.any? { |allowed| path.starts_with?(allowed) }
      url
    else
      "/dashboard"
    end
  end

  class Sessions::New
    include Azu::Endpoint(Request, NewPage)
    get "/sessions/new"

    def call : NewPage
      raw_redirect = context.request.query_params["redirect_to"]?
      redirect_to = JoobQUI.safe_redirect_url(raw_redirect)
      NewPage.new(redirect_to)
    end
  end

  class Sessions::CreateRequest
    include Azu::Request

    getter email : String
    getter password : String
    getter redirect_to : String

    validate email, message: "Email is required.", presence: true
    validate password, message: "Password is required.", presence: true
  end

  class Sessions::Create
    include Azu::Endpoint(CreateRequest, Response)

    post "/sessions"

    def call : Response
      if SessionsService.new.create(create_request.email, create_request.password)
        # Validate redirect URL to prevent open redirect attacks
        redirect_to = JoobQUI.safe_redirect_url(create_request.redirect_to.presence)
        redirect to: redirect_to, status: 302
      else
        redirect to: "/sessions/new", status: 302
      end
    end
  end

  class Sessions::Destroy
    include Azu::Endpoint(Request, Response)

    # SECURITY: Removed GET route to prevent CSRF attacks via image tags
    # Logout should only be triggered via DELETE with proper CSRF protection
    delete "/sessions"

    def call : Response
      JoobQUI.session.delete
      context.response.cookies.delete(JoobQUI.session.session_key)
      context.response.cookies.delete(JoobQUI.session.data_key)

      redirect to: "/sessions/new", status: 302
    end
  end
end
