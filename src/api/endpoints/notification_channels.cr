module JoobQUI::Api::Endpoints::NotificationChannels
  alias One = Json(Views::Channel)

  # `GET /api/v1/notification-channels`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Json(Views::Items(Views::Channel)))
    include Served

    get "/notification-channels"
    require_role :admin
    summary "List the notification channels"

    def initialize(@channels : Resources::NotificationChannels)
    end

    def call : Json(Views::Items(Views::Channel))
      Json(Views::Items(Views::Channel)).new(Views::Items(Views::Channel).new(@channels.all))
    end
  end

  # `GET /api/v1/notification-channels/:id`
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, One)
    include Served

    get "/notification-channels/:id"
    require_role :admin
    summary "Show one notification channel"

    def initialize(@channels : Resources::NotificationChannels)
    end

    def call : One
      destination = @channels.find(params["id"])
      One.new(Views::Channel.from(destination))
    end
  end

  struct CreateRequest
    include Contract
    AdminBody.fields kind, name, enabled, min_severity, email, url, secret
  end

  # `POST /api/v1/notification-channels`
  struct CreateEndpoint
    include Azu::Endpoint(CreateRequest, One)
    include Served

    post "/notification-channels"
    require_role :admin
    summary "Create a notification channel"

    def initialize(@channels : Resources::NotificationChannels)
    end

    # The session and the limit come before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      Api.require_admin_session(context.joobqui_api_request.not_nil!.principal)
      @channels.room!
    end

    def call : One
      One.new(@channels.create(api, create_request.object), 201)
    end
  end

  struct UpdateRequest
    include Contract
    AdminBody.fields name, enabled, min_severity, email, url, secret, kind
  end

  # `PUT /api/v1/notification-channels/:id`: a field left out stays as it was.
  struct UpdateEndpoint
    include Azu::Endpoint(UpdateRequest, One)
    include Served

    put "/notification-channels/:id"
    require_role :admin
    summary "Change a notification channel"

    @destination : Notifications::Destination? = nil

    def initialize(@channels : Resources::NotificationChannels)
    end

    # The session and the channel come before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      Api.require_admin_session(context.joobqui_api_request.not_nil!.principal)
      @destination = @channels.find(context.request.path_params["id"])
    end

    def call : One
      destination = @destination || raise "not prechecked"
      One.new(@channels.update(api, destination, update_request.object))
    end
  end

  # `DELETE /api/v1/notification-channels/:id`
  struct DeleteEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    delete "/notification-channels/:id"
    require_role :admin
    summary "Delete a notification channel"

    def initialize(@channels : Resources::NotificationChannels)
    end

    def call : Azu::Response::Empty
      Api.require_admin_session(api.principal)
      @channels.delete(api, @channels.find(params["id"]))
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/notification-channels/:id/test`
  struct TestEndpoint
    include Azu::Endpoint(NoInput, Json(Views::ChannelTest))
    include Served

    post "/notification-channels/:id/test"
    require_role :admin
    summary "Send a test notification through a channel"

    def initialize(@channels : Resources::NotificationChannels)
    end

    def call : Json(Views::ChannelTest)
      Json(Views::ChannelTest).new(@channels.test(api, @channels.find(params["id"])))
    end
  end
end
