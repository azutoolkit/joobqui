module JoobQUI::ControlPlane
  class PostgresManagement < ManagementStore
    def initialize(@db : DB::Database); end

    private def page(rows : Array(String), offset : Int32) : String
      {items: rows.first(25).map { |s| JSON.parse(s) }, next_offset: rows.size > 25 ? offset + 25 : nil, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def members(principal : Principal, offset : Int32) : String
      page(@db.query_all("SELECT json_build_object('id',a.id::text,'email',a.email,'name',a.username,'role','admin','active',a.active)::text FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 ORDER BY a.id LIMIT 26 OFFSET $2", principal.organization_id, offset, as: String), offset)
    end

    def audit(principal : Principal, offset : Int32) : String
      page(@db.query_all("SELECT json_build_object('id',id::text,'actor',actor,'action',action,'outcome',outcome,'environment_id',environment_id,'created_at',created_at)::text FROM control_audit WHERE organization_id=$1 ORDER BY id DESC LIMIT 26 OFFSET $2", principal.organization_id, offset, as: String), offset)
    end

    def settings(principal : Principal) : String
      org = @db.query_one("SELECT json_build_object('id',id,'slug',slug,'name',name,'revision',settings_revision)::text FROM organizations WHERE id=$1", principal.organization_id, as: String)
      {organization: JSON.parse(org), environments: [] of JSON::Any, environments_limit: 100, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def security(principal : Principal, offset : Int32) : String
      rows = @db.query_all("SELECT json_build_object('id',t.id,'account_id',t.account_id::text,'environment_id',t.environment_id,'created_at',t.created_at,'expires_at',t.expires_at,'revoked',t.revoked_at IS NOT NULL)::text FROM control_tokens t WHERE t.organization_id=$1 AND ($2 OR t.account_id=$3) ORDER BY t.created_at DESC,t.id LIMIT 26 OFFSET $4", principal.organization_id, principal.role == T::Role::Admin, principal.account_id, offset, as: String)
      response = JSON.parse(page(rows, offset))
      response.as_h["policy"] = JSON.parse({shared_login: true, token_lifetime_days: 30, browser_session_minutes: 60, role: principal.role.to_s.downcase, local_self_hosted_login: false}.to_json)
      response.to_json
    end

    def alerts(principal : Principal, environment : UUID, offset : Int32) : String
      {items: [] of JSON::Any, next_offset: nil, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def change(principal : Principal, resource : String, action : String, id : String, body : JSON::Any) : String
      @db.transaction do |tx|
        c = tx.connection
        # Serialize membership edits, last-admin checks and settings revisions.
        c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", principal.organization_id, as: UUID)
        role = Records::OrganizationMembership.on(c).where(organization_id: principal.organization_id.to_s, account_id: principal.account_id).first.try(&.role)
        raise ApiFailure.new(403, "admin_required") unless role == "admin"
        result = "{}"
        case resource
        when "access"
          target = if action == "save"
                     Records::Account.on(c).where { CQL.raw("lower(email) = ?", body["email"].as_s.strip.downcase) }.where(active: true).first.try(&.id!) || raise ApiFailure.new(422, "account_not_found")
                   else
                     id.to_i64
                   end
          raise ApiFailure.new(409, "self_membership_change") if target == principal.account_id
          old = Records::OrganizationMembership.on(c).where(organization_id: principal.organization_id.to_s, account_id: target).first.try(&.role)
          if old == "admin" && action == "remove"
            count = c.query_one("SELECT count(*) FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.role='admin' AND a.active=true", principal.organization_id, as: Int64)
            raise ApiFailure.new(409, "last_admin_required") if count <= 1
          end
          if action == "save"
            c.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES($1,$2,'admin') ON CONFLICT(organization_id,account_id) DO UPDATE SET role='admin',role_locked=true", principal.organization_id, target)
          else
            raise ApiFailure.new(404, "member_not_found") unless old
            Records::ControlToken.delete(c).where(organization_id: principal.organization_id.to_s, account_id: target).commit
            Records::ControlBrowserSession.update(c).set(revoked_at: Records.database_time(c)).where(organization_id: principal.organization_id.to_s, account_id: target).commit
            Records::OrganizationMembership.delete(c).where(organization_id: principal.organization_id.to_s, account_id: target).commit
          end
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
        Records::ControlAudit.insert(c).values(organization_id: principal.organization_id.to_s, actor: "account:#{principal.account_id}", action: "#{resource}.#{action}", outcome: "success").commit
        result
      end.not_nil!
    rescue ArgumentError | OverflowError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end
end
