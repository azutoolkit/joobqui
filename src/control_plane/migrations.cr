require "pg"
require "./tenancy"

module JoobQUI::ControlPlane
  module Migrations
    VERSION = 20261031000007_i64
    LOCK    =  7_426_121_001_i64 # shared with legacy migration runner
    SQL     = {{ read_file("#{__DIR__}/schema.sql") }}

    def self.run(db : DB::Database) : Nil
      db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
        c.exec("CREATE TABLE IF NOT EXISTS joobqui_migrations (version BIGINT PRIMARY KEY, name TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261030000001_i64, as: Int64)
          SQL.split(';').each { |statement| c.exec(statement) unless statement.strip.empty? }
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261030000001_i64, "control_plane_v1")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261031000001_i64, as: Int64)
          {{ read_file("#{__DIR__}/jobs_schema.sql") }}.split(';').each { |sql| c.exec(sql) unless sql.strip.empty? }
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261031000001_i64, "tenant_job_api")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261031000002_i64, as: Int64)
          c.exec("ALTER TABLE control_audit ADD COLUMN IF NOT EXISTS environment_id UUID")
          c.exec("ALTER TABLE control_audit ADD COLUMN IF NOT EXISTS job_id UUID")
          c.exec("CREATE INDEX IF NOT EXISTS control_audit_environment ON control_audit(organization_id,environment_id,created_at)")
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261031000002_i64, "job_audit_context")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261031000003_i64, as: Int64)
          c.exec("CREATE TABLE IF NOT EXISTS control_browser_sessions (token_hash TEXT PRIMARY KEY CHECK (length(token_hash)=64), source_token_hash TEXT NOT NULL CHECK (length(source_token_hash)=64), account_id BIGINT NOT NULL REFERENCES accounts(id), organization_id UUID REFERENCES organizations(id), environment_id UUID, expires_at TIMESTAMPTZ NOT NULL, revoked_at TIMESTAMPTZ, CHECK (environment_id IS NULL OR organization_id IS NOT NULL), FOREIGN KEY (organization_id,environment_id) REFERENCES environments(organization_id,id))")
          c.exec("CREATE INDEX IF NOT EXISTS browser_session_expiry ON control_browser_sessions(expires_at)")
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261031000003_i64, "scoped_browser_sessions")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261031000004_i64, as: Int64)
          {{ read_file("#{__DIR__}/licensing_schema.sql") }}.split(';').each { |sql| c.exec(sql) unless sql.strip.empty? }
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261031000004_i64, "paid_self_hosted_shared_login")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261031000005_i64, as: Int64)
          c.exec("ALTER TABLE accounts ADD COLUMN IF NOT EXISTS mfa_enabled BOOLEAN NOT NULL DEFAULT false")
          c.exec("ALTER TABLE accounts ADD COLUMN IF NOT EXISTS email_verified BOOLEAN NOT NULL DEFAULT true")
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261031000005_i64, "shared_password_policy")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", 20261031000006_i64, as: Int64)
          %w[licensed_oauth_codes licensed_access_tokens].each do |table|
            c.exec("ALTER TABLE #{table} DROP CONSTRAINT IF EXISTS #{table}_organization_id_account_id_fkey")
            c.exec("ALTER TABLE #{table} ADD CONSTRAINT #{table}_organization_id_account_id_fkey FOREIGN KEY(organization_id,account_id) REFERENCES organization_memberships(organization_id,account_id) ON DELETE CASCADE")
          end
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", 20261031000006_i64, "licensed_membership_revocation")
        end
        unless c.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", VERSION, as: Int64)
          {{ read_file("#{__DIR__}/management_schema.sql") }}.split(';').each { |sql| c.exec(sql) unless sql.strip.empty? }
          c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,$2)", VERSION, "tenant_management_pages")
        end
      end
    end

    def self.ready?(db : DB::Database) : Bool
      db.query_one?("SELECT version FROM joobqui_migrations WHERE version=$1", VERSION, as: Int64) == VERSION
    rescue DB::Error
      false
    end
  end
end

module JoobQUI::ControlPlane
  class PostgresReadiness < JoobQPro::Tenancy::Readiness
    def initialize(@db : DB::Database); end

    def ready? : Bool
      Migrations.ready?(@db)
    end
  end
end
