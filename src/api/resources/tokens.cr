module JoobQUI::Api::Resources
  # API tokens that admins hand out, for admins. The token itself is shown once, in the answer to creating it: only its
  # hash is kept. Tokens from `JOOBQUI_API_TOKENS` keep working and are not listed here.
  class Tokens
    PREFIX   = "jq_"
    MAX_NAME =   64
    MAX_DAYS = 3650
    # Plain text, so a name is safe in the audit log and on a page; and never shaped like the `token:<8 hex>` an
    # environment token is known by.
    NAME = /\A[\w .@\-]{1,64}\z/

    def initialize(@store : TokenStore)
    end

    def routes(router : Router) : Nil
      router.get("/tokens", role: Role::Admin, summary: "List the API tokens (never the secrets)", returns: OpenApi.of(Views::Page(ApiToken)),
        query: {"cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| Endpoint.serve(Endpoints::Tokens::ListEndpoint.new(self), req) }
      router.post("/tokens", role: Role::Admin, summary: "Create an API token; the secret is shown once, in this answer", returns: OpenApi.of(CreatedToken), status: 201, errors: [409],
        body: OpenApi.object({"name" => {type: "string", maxLength: MAX_NAME}, "role" => {type: "string", enum: %w[viewer operator admin]},
                              "expires_in_days" => {type: ["integer", "null"], minimum: 1, maximum: MAX_DAYS}}, required: ["name", "role"])) { |req| Endpoint.serve(Endpoints::Tokens::CreateEndpoint.new(self), req) }
      router.delete("/tokens/:id", role: Role::Admin, summary: "Revoke an API token", returns: OpenApi.of(ApiToken)) { |req| Endpoint.serve(Endpoints::Tokens::RevokeEndpoint.new(self), req) }
    end

    def list(offset : Int32, limit : Int32) : Views::Page(ApiToken)
      Cursor.page(offset, limit, ->(from : Int32, count : Int32) { @store.list(from, count) })
    end

    # A name as it is stored: trimmed, plain text, and not the shape of an environment token's.
    def checked_name(name : String) : String
      name = name.strip
      raise Invalid.new("name must be 1 to #{MAX_NAME} letters, digits, spaces, dots, @ or hyphens") unless NAME.matches?(name)
      raise Invalid.new("name must not look like an environment token's (8 hex digits)") if name.matches?(/\A[0-9a-fA-F]{8}\z/)

      name
    end

    def checked_role(text : String?) : Role
      Role.from_wire?(text) || raise Invalid.new("role must be viewer, operator or admin")
    end

    # When the token stops working, from `expires_in_days` as the caller sent it (absent or null: never).
    def expiry(days : JSON::Any?) : Time?
      days.try do |value|
        count = value.raw.nil? ? nil : (value.as_i64? || raise Invalid.new("expires_in_days must be a whole number"))
        raise Invalid.new("expires_in_days must be from 1 to #{MAX_DAYS}") if count && !count.in?(1_i64..MAX_DAYS.to_i64)
        count.try { |n| Time.utc + n.days }
      end
    end

    def create(req : Request, name : String, role : Role, expires : Time?) : CreatedToken
      # A token has no second step of its own. One made by nobody (an environment admin token) is never checked against the
      # owner's factor, so where a factor is required for a role no such token may have that role.
      if req.principal.account_id.nil? && Mfa::Service.required_from_env.includes?(role)
        raise Forbidden.new("Two-factor authentication is required for the #{role.wire} role, and a token made without an account cannot be held to it. Create it from a signed-in account.", "mfa_owner_required")
      end

      req.audit("token.create", name, "#{role.wire}#{expires ? ", expires #{expires.to_rfc3339}" : ", no expiry"}", critical: true)
      secret = PREFIX + Random::Secure.hex(32)
      token = begin
        @store.create(name, BearerTokens.hash(secret), role, req.principal.name, req.principal.account_id, expires)
      rescue TokenStore::NameTaken
        raise Conflict.new("A token with that name already exists.")
      end
      req.note.try { |note| note.detail = "id #{token.id}; #{note.detail}" }
      CreatedToken.new(token, secret)
    end

    def revoke(req : Request, id : Int64) : ApiToken
      req.audit("token.revoke", "id #{id}", critical: true)
      token = @store.revoke(id) || raise NotFound.new("No such token")
      req.note.try { |note| note.target = token.name; note.detail = "id #{id}" }
      token
    end
  end
end
