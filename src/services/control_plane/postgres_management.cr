require "./management"

module JoobQUI::ControlPlane
  class PostgresManagement < ManagementStore
    def initialize(@db : DB::Database); end

    private def page(rows : Array(String), offset : Int32) : String
      {items: rows.first(25).map { |s| JSON.parse(s) }, next_offset: rows.size > 25 ? offset + 25 : nil, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def members(principal : Principal, offset : Int32) : String
      page(@db.query_all("SELECT json_build_object('id',a.id::text,'email',a.email,'name',a.username,'role',m.role,'active',a.active)::text FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 ORDER BY a.id LIMIT 26 OFFSET $2", principal.organization_id, offset, as: String), offset)
    end

    def audit(principal : Principal, offset : Int32) : String
      page(@db.query_all("SELECT json_build_object('id',id::text,'actor',actor,'action',action,'outcome',outcome,'environment_id',environment_id,'created_at',created_at)::text FROM control_audit WHERE organization_id=$1 ORDER BY id DESC LIMIT 26 OFFSET $2", principal.organization_id, offset, as: String), offset)
    end

    def settings(principal : Principal) : String
      org = @db.query_one("SELECT json_build_object('id',id,'slug',slug,'name',name,'revision',settings_revision)::text FROM organizations WHERE id=$1", principal.organization_id, as: String)
      envs = @db.query_all("SELECT json_build_object('id',id,'slug',slug,'name',name,'status',status,'revision',settings_revision,'credential_revision',credential_revision)::text FROM environments WHERE organization_id=$1 ORDER BY slug LIMIT 100", principal.organization_id, as: String)
      {organization: JSON.parse(org), environments: envs.map { |s| JSON.parse(s) }, environments_limit: 100, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def security(principal : Principal, offset : Int32) : String
      rows = @db.query_all("SELECT json_build_object('id',t.id,'account_id',t.account_id::text,'environment_id',t.environment_id,'created_at',t.created_at,'expires_at',t.expires_at,'revoked',t.revoked_at IS NOT NULL)::text FROM control_tokens t WHERE t.organization_id=$1 AND ($2 OR t.account_id=$3) ORDER BY t.created_at DESC,t.id LIMIT 26 OFFSET $4", principal.organization_id, principal.role == T::Role::Admin, principal.account_id, offset, as: String)
      response = JSON.parse(page(rows, offset))
      response.as_h["policy"] = JSON.parse({shared_login: true, token_lifetime_days: 30, browser_session_minutes: 60, role: principal.role.to_s.downcase, local_self_hosted_login: false}.to_json)
      response.to_json
    end

    def alerts(principal : Principal, environment : UUID, offset : Int32) : String
      owned(@db, principal.organization_id, environment)
      page(@db.query_all("SELECT json_build_object('id',id,'environment_id',environment_id,'definition',definition,'revision',revision,'observation',observation,'observed_at',observed_at)::text FROM control_alert_rules WHERE organization_id=$1 AND environment_id=$2 ORDER BY id LIMIT 26 OFFSET $3", principal.organization_id, environment, offset, as: String), offset)
    end

    private def owned(c, org, env)
      raise ApiFailure.new(404, "environment_not_found") unless c.query_one?("SELECT id FROM environments WHERE organization_id=$1 AND id=$2", org, env, as: UUID)
    end

    def change(principal : Principal, resource : String, action : String, id : String, body : JSON::Any) : String
      @db.transaction do |tx|
        c = tx.connection
        # Serialize membership edits, last-admin checks and settings revisions.
        c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", principal.organization_id, as: UUID)
        role = c.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", principal.organization_id, principal.account_id, as: String)
        raise ApiFailure.new(403, "admin_required") unless role == "admin" || resource == "alerts" && role == "operator"
        result = "{}"
        case resource
        when "access"
          target = if action == "save"
                     c.query_one?("SELECT id FROM accounts WHERE lower(email)=$1 AND active=true", body["email"].as_s.strip.downcase, as: Int64) || raise ApiFailure.new(422, "account_not_found")
                   else
                     id.to_i64
                   end
          raise ApiFailure.new(409, "self_membership_change") if target == principal.account_id
          old = c.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", principal.organization_id, target, as: String)
          if old == "admin" && (action == "remove" || body["role"].as_s != "admin")
            count = c.query_one("SELECT count(*) FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.role='admin' AND a.active=true", principal.organization_id, as: Int64)
            raise ApiFailure.new(409, "last_admin_required") if count <= 1
          end
          if action == "save"
            c.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES($1,$2,$3) ON CONFLICT(organization_id,account_id) DO UPDATE SET role=EXCLUDED.role,role_locked=true", principal.organization_id, target, body["role"].as_s)
          else
            raise ApiFailure.new(404, "member_not_found") unless old
            c.exec("DELETE FROM control_tokens WHERE organization_id=$1 AND account_id=$2", principal.organization_id, target)
            c.exec("UPDATE control_browser_sessions SET revoked_at=now() WHERE organization_id=$1 AND account_id=$2", principal.organization_id, target)
            c.exec("DELETE FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", principal.organization_id, target)
          end
        when "settings"
          revision = body["revision"].as_i64
          changed = if action == "save"
                      c.exec("UPDATE organizations SET name=$1,settings_revision=settings_revision+1 WHERE id=$2 AND settings_revision=$3", body["name"].as_s.strip, principal.organization_id, revision).rows_affected
                    else
                      env = UUID.new(id)
                      owned(c, principal.organization_id, env)
                      c.exec("UPDATE environments SET name=$1,status=CASE WHEN $2 THEN CASE WHEN status='disabled' THEN 'pending' ELSE status END ELSE 'disabled' END,settings_revision=settings_revision+1,updated_at=now() WHERE organization_id=$3 AND id=$4 AND settings_revision=$5", body["name"].as_s.strip, body["enabled"].as_bool, principal.organization_id, env, revision).rows_affected
                    end
          raise ApiFailure.new(409, "settings_changed") if changed == 0
        when "security"
          if action == "create"
            env = body["environment_id"]?.try(&.as_s?).try { |v| UUID.new(v) }
            owned(c, principal.organization_id, env) if env
            expires = Time.utc + 30.days
            token = Identity::Runtime.default(@db).issue("token", "account:#{principal.account_id}", "console:read console:write", "api", expires,
              {"kind" => "human", "mfa_verified" => true} of String => Authly::AdditionalClaim)
            key = UUID.random
            c.exec("INSERT INTO control_tokens(id,token_hash,organization_id,account_id,environment_id,expires_at) VALUES($1,$2,$3,$4,$5,$6)", key, Digest::SHA256.hexdigest(token), principal.organization_id, principal.account_id, env, expires)
            result = {token: token, id: key.to_s}.to_json
          else
            changed = c.exec("UPDATE control_tokens SET revoked_at=now() WHERE organization_id=$1 AND id=$2 AND revoked_at IS NULL", principal.organization_id, UUID.new(id)).rows_affected
            raise ApiFailure.new(404, "token_not_found") if changed == 0
          end
        when "alerts"
          env = UUID.new(body["environment_id"].as_s)
          owned(c, principal.organization_id, env)
          key = UUID.new(id)
          rev = body["revision"].as_i64
          if action == "remove"
            changed = c.exec("DELETE FROM control_alert_rules WHERE organization_id=$1 AND environment_id=$2 AND id=$3 AND revision=$4", principal.organization_id, env, key, rev).rows_affected
          else
            if rev == 0
              count = c.query_one("SELECT count(*) FROM control_alert_rules WHERE organization_id=$1 AND environment_id=$2", principal.organization_id, env, as: Int64)
              raise ApiFailure.new(409, "alert_limit_reached") if count >= 32
            end
            definition = {name: body["name"].as_s.strip, metric: body["metric"].as_s, threshold: body["threshold"].as_i64, enabled: body["enabled"].as_bool}.to_json
            changed = if rev == 0
                        c.exec("INSERT INTO control_alert_rules(id,organization_id,environment_id,definition) VALUES($1,$2,$3,$4::jsonb) ON CONFLICT(id) DO NOTHING", key, principal.organization_id, env, definition).rows_affected
                      else
                        c.exec("UPDATE control_alert_rules SET definition=$1::jsonb,revision=revision+1,observation='{}',observed_at=NULL WHERE organization_id=$2 AND environment_id=$3 AND id=$4 AND revision=$5", definition, principal.organization_id, env, key, rev).rows_affected
                      end
          end
          raise ApiFailure.new(409, "settings_changed") if changed == 0
        end
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES($1,$2,$3,'success')", principal.organization_id, "account:#{principal.account_id}", "#{resource}.#{action}")
        result
      end.not_nil!
    rescue ArgumentError | OverflowError
      raise ApiFailure.new(422, "invalid_management_request")
    end
  end
end
