module JoobQUI::Api
  # An account as its subject may ask for it: the row without the password hash, and the audit events that name it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record AccountExport, account : ExportedAccount, audit_events : Array(AuditEvent), audit_events_truncated : Bool, exported_at : Int64 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record ExportedAccount, id : Int64, email : String, username : String, role : String, active : Bool, created_at : Int64, updated_at : Int64,
    oidc_issuer : String?, oidc_subject : String?, mfa_enabled : Bool do
    include JSON::Serializable
  end

  # What erasing an account did. `sessions_ended` false: Redis did not answer, the account's cookies stay valid until
  # they expire (the account itself is inactive, which every request checks within `AccountStanding::TTL`).
  record Erased, id : Int64, tombstone : String, revoked_tokens : Int32, audit_rows : Int32, sessions_ended : Bool do
    include JSON::Serializable
  end

  # Personal-data requests about one account.
  abstract class Governance
    # Raised for an account that was erased already.
    class AlreadyErased < Exception
      def initialize
        super("This account has been erased already.")
      end
    end

    abstract def erase(id : Int64) : Erased
    abstract def export(id : Int64) : AccountExport?
  end
end

module JoobQUI::Api::Resources
  # Erasing an account and exporting what is held about it, for admins.
  class Governance
    def initialize(@governance : Api::Governance, @audit : AuditLog)
    end

    def routes(router : Router) : Nil
      router.get("/users/:id/export", role: Role::Admin, summary: "Export an account (without its hash) and the audit events that name it", returns: OpenApi.of(AccountExport), errors: [404]) { |req| export(req) }
      router.post("/users/:id/erase", role: Role::Admin, summary: "Erase an account for good: tombstone its email and username, end its sessions, revoke its tokens", returns: OpenApi.of(Erased), errors: [404, 409]) { |req| erase(req) }
    end

    # The account row without its hash and the audit events that name it as actor or target. It holds personal data,
    # so reading it is itself audited (the target is the id, not the address). The handler records only unsafe methods,
    # so this GET writes its own row, after the account is known to exist.
    private def export(req : Request) : Response
      id = account_id(req)
      data = @governance.export(id) || raise NotFound.new("No such account")
      principal = req.principal
      @audit.record(principal.name, principal.role.wire, req.client, "user.export", "account #{id}")
      Response.ok(data)
    end

    # Deactivates the account, ends its sessions, revokes its tokens and replaces its email and username with
    # `erased-<id>@invalid`; the row and the audit trail stay, with the old email and username in audit rows rewritten
    # to the same text. Cannot be undone. Refused for the last active admin and for your own account.
    private def erase(req : Request) : Response
      Api.refuse_env_token_admin(req.principal)
      id = account_id(req)
      note = req.audit("user.erase", "account #{id}", critical: true)
      raise Conflict.new("You cannot erase your own account; ask another admin.") if req.principal.account_id == id

      erased = begin
        @governance.erase(id)
      rescue ex : Directory::LastAdmin
        raise Conflict.new(ex.message.to_s)
      rescue ex : Directory::NotFound
        raise NotFound.new("No such account")
      rescue ex : Api::Governance::AlreadyErased
        raise Conflict.new(ex.message.to_s)
      end
      extras = ["#{erased.revoked_tokens} token#{"s" unless erased.revoked_tokens == 1} revoked", "#{erased.audit_rows} audit rows rewritten"]
      extras << "sessions not ended" unless erased.sessions_ended
      note.detail = extras.join(", ")
      Response.ok(erased)
    end

    private def account_id(req : Request) : Int64
      req.params["id"].to_i64? || raise NotFound.new("No such account")
    end
  end
end
