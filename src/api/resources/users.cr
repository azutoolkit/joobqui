module JoobQUI::Api::Resources
  # Who has an account and what they may do, for admins. Changing a role or deactivating an account ends that
  # account's sessions, and the last active admin can be neither demoted nor deactivated.
  class Users
    def initialize(@directory : Directory)
    end

    def routes(router : Router) : Nil
      router.get("/users", role: Role::Admin) { |req| list(req) }
      router.put("/users/:id", role: Role::Admin) { |req| update(req) }
    end

    private def list(req : Request) : Response
      page = Cursor.page(Cursor.decode(req.text("cursor")), req.int("limit", 50), ->(offset : Int32, count : Int32) { @directory.list(offset, count) })
      Response.ok(page)
    end

    # `{role}` or `{active}`: one change per call, so a refusal never leaves the other half done.
    private def update(req : Request) : Response
      id = req.params["id"].to_i64? || raise NotFound.new("No such account")
      member = @directory.find(id) || raise NotFound.new("No such account")
      body = req.object
      role = body["role"]?
      active = body["active"]?
      raise Invalid.new("Send either role or active") if role.nil? == active.nil?

      if role
        wanted = Role.from_wire?(role.as_s?) || raise Invalid.new("role must be viewer, operator or admin")
        req.audit("user.role", member.email, "#{member.role} -> #{wanted.wire}")
        Response.ok(guarded { @directory.change_role(id, wanted) })
      else
        on = active.try(&.as_bool?)
        raise Invalid.new("active must be true or false") if on.nil?

        req.audit(on ? "user.activate" : "user.deactivate", member.email)
        Response.ok(guarded { @directory.set_active(id, on) })
      end
    end

    private def guarded(& : -> Member) : Member
      yield
    rescue ex : Directory::LastAdmin
      raise Conflict.new(ex.message.to_s)
    end
  end
end
