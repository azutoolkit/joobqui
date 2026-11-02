module JoobQUI::Api::Endpoints::Users
  alias Listing = Json(Views::Page(Member))

  # `GET /api/v1/users`
  struct ListEndpoint
    include Azu::Endpoint(NoInput, Listing)
    include Served

    get "/users"
    require_role :admin
    summary "List the accounts"

    def initialize(@users : Resources::Users)
    end

    def call : Listing
      offset = Cursor.decode(api.text("cursor"))
      Listing.new(@users.list(offset, api.int("limit", 50)))
    end
  end

  # `{role}` or `{active}`, as the caller sent them: a key that is present but null counts as sent.
  struct UpdateRequest
    include Contract
    AdminBody.fields role, active
  end

  # `PUT /api/v1/users/:id`: one change per call, so a refusal never leaves the other half done.
  struct UpdateEndpoint
    include Azu::Endpoint(UpdateRequest, Json(Member))
    include Served

    put "/users/:id"
    require_role :admin
    summary "Change an account's role or switch it on or off (one per call)"

    @member : Member? = nil

    def initialize(@users : Resources::Users)
    end

    # The session and the account come before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      req = context.joobqui_api_request.not_nil!
      Api.require_admin_session(req.principal)
      id = context.request.path_params["id"].to_i64? || raise NotFound.new("No such account")
      @member = @users.member(id)
    end

    def call : Json(Member)
      member = @member || raise "not prechecked"
      body = update_request
      raise Invalid.new("Send either role or active") if body.role_present? == body.active_present?

      changed = if body.role_present?
                  wanted = Role.from_wire?(body.role.try(&.as_s?)) || raise Invalid.new("role must be viewer, operator or admin")
                  @users.change_role(api, member, wanted)
                else
                  on = body.active.try(&.as_bool?)
                  raise Invalid.new("active must be true or false") if on.nil?

                  @users.set_active(api, member, on)
                end
      Json(Member).new(changed)
    end
  end
end
