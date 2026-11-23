module JoobQUI::ControlPlane
  class PostgresManagement < ManagementStore
    ROLE_RANK = {"viewer" => 0, "operator" => 1, "admin" => 2}

    def initialize(@db : DB::Database, @invitations : Invitations? = nil); end

    def invitations(principal : Principal) : String
      (@invitations || raise ApiFailure.new(503, "invitations_unavailable")).pending(principal.organization_id)
    end

    private def page(rows : Array(String), offset : Int32) : String
      {items: rows.first(25).map { |s| JSON.parse(s) }, next_offset: rows.size > 25 ? offset + 25 : nil, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def members(principal : Principal, offset : Int32) : String
      page(@db.query_all("SELECT json_build_object('id',a.id::text,'email',a.email,'name',a.username,'role',m.role,'role_locked',m.role_locked,'active',a.active)::text FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 ORDER BY a.id LIMIT 26 OFFSET $2", principal.organization_id, offset, as: String), offset)
    end

    def audit(principal : Principal, offset : Int32) : String
      page(@db.query_all("SELECT json_build_object('id',id::text,'actor',actor,'action',action,'outcome',outcome,'environment_id',environment_id,'created_at',created_at)::text FROM control_audit WHERE organization_id=$1 ORDER BY id DESC LIMIT 26 OFFSET $2", principal.organization_id, offset, as: String), offset)
    end

    def settings(principal : Principal) : String
      org = @db.query_one("SELECT json_build_object('id',id,'slug',slug,'name',name,'revision',settings_revision)::text FROM organizations WHERE id=$1", principal.organization_id, as: String)
      {organization: JSON.parse(org), observed_at: Time.utc.to_rfc3339}.to_json
    end

    def security(principal : Principal, offset : Int32) : String
      rows = @db.query_all("SELECT json_build_object('id',t.id,'account_id',t.account_id::text,'environment_id',t.environment_id,'created_at',t.created_at,'expires_at',t.expires_at,'revoked',t.revoked_at IS NOT NULL)::text FROM control_tokens t WHERE t.organization_id=$1 AND ($2 OR t.account_id=$3) ORDER BY t.created_at DESC,t.id LIMIT 26 OFFSET $4", principal.organization_id, principal.role == T::Role::Admin, principal.account_id, offset, as: String)
      response = JSON.parse(page(rows, offset))
      response.as_h["policy"] = JSON.parse({shared_login: true, token_lifetime_days: 30, browser_session_minutes: 60, role: principal.role.to_s.downcase, local_self_hosted_login: false}.to_json)
      response.to_json
    end

    def change(principal : Principal, resource : String, action : String, id : String, body : JSON::Any) : String
      # The invitation to mail once the change is committed: address, organization name, token.
      invitation : {String, String, String}? = nil
      answer = @db.transaction do |tx|
        c = tx.connection
        # Serialize membership edits, last-admin checks and settings revisions.
        c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", principal.organization_id, as: UUID)
        role = Records::OrganizationMembership.on(c).where(organization_id: principal.organization_id.to_s, account_id: principal.account_id).first.try(&.role)
        raise ApiFailure.new(403, "admin_required") unless role == "admin"
        result = "{}"
        audit_action = nil
        case resource
        when "access"
          target = if action == "save"
                     email = body["email"].as_s.strip.downcase
                     # A member's role is changed here and now. Anyone else is invited by mail and joins only by
                     # accepting: the answer is the same whether or not the address has an account, so an admin
                     # learns nothing about who is registered and adds nobody who did not agree.
                     member = c.query_one?("SELECT a.id FROM accounts a JOIN organization_memberships m ON m.account_id=a.id AND m.organization_id=$1 WHERE lower(a.email)=$2", principal.organization_id, email, as: Int64)
                     unless member
                       invitations = @invitations || raise ApiFailure.new(503, "invitations_unavailable")
                       invitation_id, token = invitations.issue(c, principal.organization_id, principal.account_id, email, body["role"].as_s)
                       name = c.query_one("SELECT name FROM organizations WHERE id=$1", principal.organization_id, as: String)
                       invitation = {email, name, token}
                       Records::ControlAudit.insert(c).values(organization_id: principal.organization_id.to_s, actor: "account:#{principal.account_id}", action: "access.invite:#{invitation_id}:#{body["role"].as_s}", outcome: "success").commit
                       next %({"invited":true})
                     end
                     member
                   else
                     id.to_i64
                   end
          raise ApiFailure.new(409, "self_membership_change") if target == principal.account_id
          # The caller is an active admin and cannot change its own membership, so the organization keeps an admin.
          old = Records::OrganizationMembership.on(c).where(organization_id: principal.organization_id.to_s, account_id: target).first.try(&.role)
          new_role = action == "save" ? body["role"].as_s : nil
          raise ApiFailure.new(404, "member_not_found") unless old || new_role
          # A removed or demoted member loses the tokens and sessions it holds here (roles are read on every request,
          # so this also ends any client that cached what the old role allowed).
          if old && (new_role.nil? || ROLE_RANK[new_role] < ROLE_RANK[old])
            Records::ControlToken.delete(c).where(organization_id: principal.organization_id.to_s, account_id: target).commit
            Records::ControlBrowserSession.update(c).set(revoked_at: Records.database_time(c)).where(organization_id: principal.organization_id.to_s, account_id: target).commit
          end
          if new_role
            c.exec("INSERT INTO organization_memberships(organization_id,account_id,role,role_locked) VALUES($1,$2,$3,true) ON CONFLICT(organization_id,account_id) DO UPDATE SET role=EXCLUDED.role,role_locked=true", principal.organization_id, target, new_role)
          else
            Records::OrganizationMembership.delete(c).where(organization_id: principal.organization_id.to_s, account_id: target).commit
          end
          # The audit row names the member and the change (ids and role names only).
          audit_action = if new_role.nil?
                           "access.remove:#{target}"
                         elsif old
                           "access.role:#{target}:#{old}->#{new_role}"
                         else
                           "access.add:#{target}:#{new_role}"
                         end
          result = %({"invited":false})
        when "invitations"
          (@invitations || raise ApiFailure.new(503, "invitations_unavailable")).revoke(c, principal.organization_id, UUID.new(id))
          audit_action = "access.invite_revoke:#{UUID.new(id)}"
        when "settings"
          revision = body["revision"].as_i64
          changed = if action == "save"
                      c.exec("UPDATE organizations SET name=$1,settings_revision=settings_revision+1 WHERE id=$2 AND settings_revision=$3", body["name"].as_s.strip, principal.organization_id, revision).rows_affected
                    else
                      0
                    end
          raise ApiFailure.new(409, "settings_changed") if changed == 0
        when "security"
          if action == "create"
            env = body["environment_id"]?.try(&.as_s?).try { |v| UUID.new(v) }
            expires = Time.utc + 30.days
            token = Identity::Runtime.default(@db).issue("token", "account:#{principal.account_id}", "console:read console:write", "api", expires,
              {"kind" => "human", "mfa_verified" => true} of String => Authly::AdditionalClaim)
            key = UUID.random
            c.exec("INSERT INTO control_tokens(id,token_hash,organization_id,account_id,environment_id,expires_at) VALUES($1,$2,$3,$4,$5,$6)", key, Digest::SHA256.hexdigest(token), principal.organization_id, principal.account_id, env, expires)
            result = {token: token, id: key.to_s}.to_json
          else
            changed = Records::ControlToken.update(c).set(revoked_at: Records.database_time(c)).where(organization_id: principal.organization_id.to_s, id: UUID.new(id).to_s, revoked_at: nil).commit.rows_affected
            raise ApiFailure.new(404, "token_not_found") if changed == 0
          end
        end
        Records::ControlAudit.insert(c).values(organization_id: principal.organization_id.to_s, actor: "account:#{principal.account_id}", action: audit_action || "#{resource}.#{action}", outcome: "success").commit
        result
      end.not_nil!
      invitation.try { |mail| @invitations.try(&.deliver(mail[0], mail[1], mail[2])) }
      answer
    rescue ArgumentError | OverflowError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end
end
