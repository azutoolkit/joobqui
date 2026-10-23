module JoobQUI::Api::Resources
  # Who has an account and what they may do, for admins. Changing a role or deactivating an account ends that
  # account's sessions; demoting or deactivating it also revokes the API tokens it made; and the last active admin can
  # be neither demoted nor deactivated.
  class Users
    def initialize(@directory : Directory)
    end

    def routes(router : Router) : Nil
      router.get("/users", role: Role::Admin, summary: "List the accounts", returns: OpenApi.of(Views::Page(Member)),
        query: {"cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| list(req) }
      router.put("/users/:id", role: Role::Admin, summary: "Change an account's role or switch it on or off (one per call)", returns: OpenApi.of(Member), errors: [409],
        body: OpenApi.object({"role" => {type: "string", enum: %w[viewer operator admin]}, "active" => {type: "boolean"}})) { |req| update(req) }
    end

    private def list(req : Request) : Response
      page = Cursor.page(Cursor.decode(req.text("cursor")), req.int("limit", 50), ->(offset : Int32, count : Int32) { @directory.list(offset, count) })
      Response.ok(page)
    end

    # `{role}` or `{active}`: one change per call, so a refusal never leaves the other half done. Demoting and
    # deactivating, and changing a role either way, write an intent row first and are refused (503) if it cannot be written.
    private def update(req : Request) : Response
      Api.require_admin_session(req.principal)
      id = req.params["id"].to_i64? || raise NotFound.new("No such account")
      member = @directory.find(id) || raise NotFound.new("No such account")
      body = req.object
      role = body["role"]?
      active = body["active"]?
      raise Invalid.new("Send either role or active") if role.nil? == active.nil?

      if role
        wanted = Role.from_wire?(role.as_s?) || raise Invalid.new("role must be viewer, operator or admin")
        note = req.audit("user.role", member.email, "-> #{wanted.wire}", critical: true)
        changed = guarded { @directory.change_role(id, wanted, locked: true) }
        note.detail = "#{changed.previous} -> #{wanted.wire}" # what it was under the lock, not when we looked
        report(note, changed)
      else
        on = active.try(&.as_bool?)
        raise Invalid.new("active must be true or false") if on.nil?

        note = req.audit(on ? "user.activate" : "user.deactivate", member.email, critical: true)
        report(note, guarded { @directory.set_active(id, on) })
      end
    end

    # Says in the audit row what else the change did, and answers with the account.
    private def report(note : AuditNote, changed : Changed) : Response
      extras = [] of String
      extras << "#{changed.revoked_tokens} token#{"s" unless changed.revoked_tokens == 1} revoked" if changed.revoked_tokens > 0
      extras << "sessions not ended" unless changed.sessions_ended
      note.detail = [note.detail, extras.join(", ").presence].compact.join("; ").presence
      Response.ok(changed.member)
    end

    private def guarded(& : -> Changed) : Changed
      yield
    rescue ex : Directory::LastAdmin
      raise Conflict.new(ex.message.to_s)
    rescue ex : Directory::NotFound
      raise NotFound.new("No such account")
    rescue ex : Directory::Invalid
      raise Invalid.new(ex.message.to_s)
    end
  end
end
