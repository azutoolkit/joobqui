module JoobQUI::Api::Resources
  # Who has an account and what they may do, for admins. Changing a role or deactivating an account ends that
  # account's sessions; demoting or deactivating it also revokes the API tokens it made; and the last active admin can
  # be neither demoted nor deactivated.
  class Users
    def initialize(@directory : Directory)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Users::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Users::UpdateEndpoint.new(self), prefix: Handler::PREFIX)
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
