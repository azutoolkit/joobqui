require "spec"
require "../../src/db/migrations"
require "../../src/db/control_plane_migrations"

# A separate PostgreSQL namespace keeps these upgrade scenarios away from the
# application fixtures. Every example removes its namespace on exit.
private def with_migration_database(& : DB::Connection ->)
  JOOBQ_DB.with_connection do |connection|
    name = "migration_spec_#{Random::Secure.hex(8)}"
    connection.exec("CREATE SCHEMA #{name}")
    connection.exec("SET search_path TO #{name}")
    begin
      yield connection
    ensure
      connection.exec("RESET search_path")
      connection.exec("DROP SCHEMA #{name} CASCADE")
    end
  end
end

describe "CQL migration adoption" do
  it "builds a fresh self-hosted database once and excludes control-plane migrations" do
    with_migration_database do |db|
      2.times { JoobQUI::Migrations.run(db) }
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(10)
      db.query_one("SELECT count(*) FROM joobqui_migrations", as: Int64).should eq(10)
      db.query_one("SELECT to_regclass('organizations')::text", as: String?).should be_nil
      db.query_one("SELECT column_default FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='accounts' AND column_name='role'", as: String).should contain("viewer")
      db.exec("INSERT INTO accounts (email,password_hash,username) VALUES ('a@example.test','hash','a')")
      db.exec("INSERT INTO mfa_recovery_codes (account_id,code_hash) SELECT id,'hash' FROM accounts")
      db.exec("DELETE FROM accounts")
      db.query_one("SELECT count(*) FROM mfa_recovery_codes", as: Int64).should eq(0)
    end
  end

  it "imports existing versions without replaying an account role backfill" do
    with_migration_database do |db|
      db.exec("CREATE TABLE accounts (id BIGSERIAL PRIMARY KEY, email VARCHAR(255), username VARCHAR(100), password_hash VARCHAR(255), active BOOLEAN, role VARCHAR(20) NOT NULL DEFAULT 'viewer')")
      db.exec("INSERT INTO accounts (email,username,password_hash,active,role) VALUES ('existing@example.test','existing','unchanged',true,'viewer')")
      db.exec("CREATE TABLE joobqui_migrations (version BIGINT PRIMARY KEY, name TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
      db.exec("INSERT INTO joobqui_migrations (version,name) VALUES (20261023000001,'add_role_to_accounts')")
      2.times { JoobQUI::Migrations.run(db) }
      db.query_one("SELECT role FROM accounts", as: String).should eq("viewer")
      db.query_one("SELECT password_hash FROM accounts", as: String).should eq("unchanged")
      db.query_one("SELECT count(*) FROM cql_schema_migrations WHERE version=20261023000001", as: Int64).should eq(1)
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(10)
    end
  end

  it "rolls back all pending DDL and history if a migration fails" do
    with_migration_database do |db|
      # An incompatible pre-existing tokens table makes the creator backfill fail.
      db.exec("CREATE TABLE tokens (id BIGSERIAL PRIMARY KEY)")
      expect_raises(PQ::PQError) { JoobQUI::Migrations.run(db) }
      %w[accounts audit_events cql_schema_migrations joobqui_migrations].each do |table|
        db.query_one("SELECT to_regclass($1)::text", table, as: String?).should be_nil
      end
    end
  end

  it "builds the control-plane profile without loading self-hosted tables" do
    with_migration_database do |db|
      mapping = JoobQUI::ControlPlane::Records::SCHEMA
      2.times do
        schema = JoobQUI::Database.bind(mapping, db)
        JoobQUI::Database.migrate(schema, "JoobQUI::ControlPlane::Migrations::", "src/db/control_plane_schema.cr", :SCHEMA)
      end
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(8)
      db.query_one("SELECT to_regclass('tokens')::text", as: String?).should be_nil
      db.query_one("SELECT to_regclass('organization_memberships')::text", as: String?).should eq("organization_memberships")
    end
  end
end
