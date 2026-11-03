module JoobQUI::ControlPlane::Migrations
  class AuthlyRevocation < CQL::Migration(20261031000012_i64)
    def up
      schema.alter(:organization_memberships) { add_column :role_locked, Bool, default: true }
      # PostgreSQL triggers cover CLI writes and both credential generations in
      # the transaction that changes authority, including old compatibility nodes.
      schema.exec(<<-SQL)
        CREATE FUNCTION authly_revoke_account() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          IF NEW.password_hash IS DISTINCT FROM OLD.password_hash OR NEW.active IS DISTINCT FROM OLD.active OR NEW.mfa_enabled IS DISTINCT FROM OLD.mfa_enabled THEN
            UPDATE control_sessions SET revoked_at=now() WHERE account_id=NEW.id AND revoked_at IS NULL;
            UPDATE control_browser_sessions SET revoked_at=now() WHERE account_id=NEW.id AND revoked_at IS NULL;
            UPDATE control_tokens SET revoked_at=now() WHERE account_id=NEW.id AND revoked_at IS NULL;
            UPDATE licensed_access_tokens SET revoked_at=now() WHERE account_id=NEW.id AND revoked_at IS NULL;
            UPDATE authly_clients SET revision=revision+1,revoked_at=now() WHERE account_id=NEW.id;
            DELETE FROM licensed_oauth_codes WHERE account_id=NEW.id;
            DELETE FROM authly_states WHERE payload->>'account_id'=NEW.id::text;
          END IF;
          RETURN NEW;
        END $$;
        SQL
      schema.exec("CREATE TRIGGER authly_account_changed AFTER UPDATE ON accounts FOR EACH ROW EXECUTE FUNCTION authly_revoke_account()")
      schema.exec(<<-SQL)
        CREATE FUNCTION authly_revoke_membership() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          IF TG_OP='DELETE' OR NEW.role IS DISTINCT FROM OLD.role THEN
            UPDATE authly_clients SET revision=revision+1,revoked_at=CASE WHEN TG_OP='DELETE' THEN now() ELSE revoked_at END WHERE organization_id=OLD.organization_id AND account_id=OLD.account_id;
            DELETE FROM licensed_oauth_codes WHERE organization_id=OLD.organization_id AND account_id=OLD.account_id;
          END IF;
          RETURN NULL;
        END $$;
        SQL
      schema.exec("CREATE TRIGGER authly_membership_changed AFTER UPDATE OR DELETE ON organization_memberships FOR EACH ROW EXECUTE FUNCTION authly_revoke_membership()")
      schema.exec(<<-SQL)
        DO $$ BEGIN
          IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='accounts' AND column_name='oidc_subject') THEN
            INSERT INTO authly_external_identities(id,account_id,issuer,subject)
            SELECT gen_random_uuid(),id,oidc_issuer,oidc_subject FROM accounts WHERE oidc_issuer IS NOT NULL AND oidc_subject IS NOT NULL ON CONFLICT(issuer,subject) DO NOTHING;
          END IF;
        END $$;
        SQL
    end

    def down
      ["DROP TRIGGER authly_account_changed ON accounts", "DROP TRIGGER authly_membership_changed ON organization_memberships", "DROP FUNCTION authly_revoke_account()", "DROP FUNCTION authly_revoke_membership()"].each { |sql| schema.exec(sql) }
      schema.alter(:organization_memberships) { drop_column :role_locked }
    end
  end
end
