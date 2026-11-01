module JoobQUI::Api::Resources
  # Who has an account and what they may do, for admins. Changing a role or deactivating an account ends that
  # account's sessions; demoting or deactivating it also revokes the API tokens it made; and the last active admin can
  # be neither demoted nor deactivated.
  class Users
    def initialize(@directory : Directory)
    end

    def routes(router : Router) : Nil
      router.get("/users", role: Role::Admin, summary: "List the accounts", returns: OpenApi.of(Views::Page(Member)),
        query: {"cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| Endpoint.serve(Endpoints::Users::ListEndpoint.new(self), req) }
      router.put("/users/:id", role: Role::Admin, summary: "Change an account's role or switch it on or off (one per call)", returns: OpenApi.of(Member), errors: [409],
        body: OpenApi.object({"role" => {type: "string", enum: %w[viewer operator admin]}, "active" => {type: "boolean"}})) { |req| Endpoint.serve(Endpoints::Users::UpdateEndpoint.new(self), req) }
    end

    def list(offset : Int32, limit : Int32) : Views::Page(Member)
      Cursor.page(offset, limit, ->(from : Int32, count : Int32) { @directory.list(from, count) })
    end

    # The account a change is about.
    def member(id : Int64) : Member
      @directory.find(id) || raise NotFound.new("No such account")
    end

    # Demoting and deactivating, and changing a role either way, write an intent row first and are refused (503) if it
    # cannot be written.
    def change_role(req : Request, member : Member, wanted : Role) : Member
      note = req.audit("user.role", member.email, "-> #{wanted.wire}", critical: true)
      changed = guarded { @directory.change_role(member.id, wanted, locked: true) }
      note.detail = "#{changed.previous} -> #{wanted.wire}" # what it was under the lock, not when we looked
      report(note, changed)
    end

    def set_active(req : Request, member : Member, on : Bool) : Member
      note = req.audit(on ? "user.activate" : "user.deactivate", member.email, critical: true)
      report(note, guarded { @directory.set_active(member.id, on) })
    end

    # Says in the audit row what else the change did, and answers with the account.
    private def report(note : AuditNote, changed : Changed) : Member
      extras = [] of String
      extras << "#{changed.revoked_tokens} token#{"s" unless changed.revoked_tokens == 1} revoked" if changed.revoked_tokens > 0
      extras << "sessions not ended" unless changed.sessions_ended
      note.detail = [note.detail, extras.join(", ").presence].compact.join("; ").presence
      changed.member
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
