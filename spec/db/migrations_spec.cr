require "spec"
require "../../src/joobqui"

# Every example gets a separate PostgreSQL namespace, removed on exit.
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

describe "CQL migrations" do
  it "builds a fresh self-hosted database once and excludes control-plane migrations" do
    with_migration_database do |db|
      2.times { JoobQUI::Migrations.run(db) }
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(13)
      db.query_one("SELECT to_regclass('joobqui_migrations')::text", as: String?).should be_nil
      db.query_one("SELECT to_regclass('organizations')::text", as: String?).should be_nil
      db.query_one("SELECT column_default FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='accounts' AND column_name='role'", as: String).should contain("viewer")
      db.exec("INSERT INTO accounts (email,password_hash,username) VALUES ('a@example.test','hash','a')")
      db.exec("INSERT INTO mfa_recovery_codes (account_id,code_hash) SELECT id,'hash' FROM accounts")
      db.exec("DELETE FROM accounts")
      db.query_one("SELECT count(*) FROM mfa_recovery_codes", as: Int64).should eq(0)
    end
  end

  it "enforces case-insensitive token names without a legacy data backfill" do
    with_migration_database do |db|
      JoobQUI::Migrations.run(db)
      db.exec("INSERT INTO tokens(name,token_hash,role,created_by,created_at) VALUES ('Deploy','first','viewer','test',now())")
      expect_raises(CQL::Postgres::UniqueViolation) do
        db.exec("INSERT INTO tokens(name,token_hash,role,created_by,created_at) VALUES ('deploy','second','viewer','test',now())")
      end
    end
  end

  it "lets CQL roll back pending DDL and version records on failure, then retry" do
    with_migration_database do |db|
      # An incompatible table makes the token index fail after earlier DDL ran.
      db.exec("CREATE TABLE tokens (id BIGSERIAL PRIMARY KEY)")
      expect_raises(CQL::Postgres::UndefinedColumn) { JoobQUI::Migrations.run(db) }
      %w[accounts audit_events].each do |table|
        db.query_one("SELECT to_regclass($1)::text", table, as: String?).should be_nil
      end
      # CQL creates its ledger before the pending migration batch begins.
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(0)
      db.exec("DROP TABLE tokens")
      JoobQUI::Migrations.run(db)
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(13)
    end
  end

  it "builds the control-plane profile without self-hosted tables" do
    with_migration_database do |db|
      2.times { JoobQUI::ControlPlane::Migrations.run(db) }
      db.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(28)
      db.query_one("SELECT to_regclass('pro_usage_reports_reported_at')::text", as: String?).should eq("pro_usage_reports_reported_at")
      db.query_one("SELECT to_regclass('tokens')::text", as: String?).should be_nil
      db.query_one("SELECT to_regclass('organization_memberships')::text", as: String?).should eq("organization_memberships")
    end
  end

  it "upgrades a control-plane database left at an earlier version, in a new process, and rolls back again" do
    mapping = JoobQUI::ControlPlane::Records::SCHEMA
    config = CQL::MigratorConfig.new(auto_sync: false, migration_namespace: "JoobQUI::ControlPlane::Migrations::")
    {20261108000002_i64, 20261108000003_i64}.each do |version|
      with_migration_database do |db|
        CQL::Migrator.new(mapping.bind(db), config).up_to(version)
        db.query_one("SELECT to_regclass('licensed_enrollment_codes')::text", as: String?).should eq("licensed_enrollment_codes")
        # Each step runs in a migrator of its own, as a new release does: no migration may rely on a table the mapping
        # no longer declares.
        CQL::Migrator.new(mapping.bind(db), config).up
        # Kept (unused) for the replicas of the previous release during a rolling deploy.
        db.query_one("SELECT to_regclass('licensed_enrollment_codes')::text", as: String?).should eq("licensed_enrollment_codes")
        db.query_one("SELECT to_regclass('licensed_device_requests')::text", as: String?).should eq("licensed_device_requests")
        CQL::Migrator.new(mapping.bind(db), config).down_to(version)
        db.query_one("SELECT to_regclass('licensed_enrollment_codes')::text", as: String?).should eq("licensed_enrollment_codes")
        db.query_one("SELECT to_regclass('licensed_device_requests')::text", as: String?).should be_nil
        CQL::Migrator.new(mapping.bind(db), config).down
        db.query_one("SELECT to_regclass('licensed_enrollment_codes')::text", as: String?).should be_nil
      end
    end
  end

  it "checks readiness without creating a ledger and rejects missing intermediate versions" do
    with_migration_database do |db|
      JoobQUI::ControlPlane::Migrations.ready?(db).should be_false
      db.query_one("SELECT to_regclass('cql_schema_migrations')::text", as: String?).should be_nil
      JoobQUI::Migrations.run(db)
      JoobQUI::ControlPlane::Migrations.ready?(db).should be_false
    end
    with_migration_database do |db|
      JoobQUI::ControlPlane::Migrations.run(db)
      JoobQUI::ControlPlane::Migrations.ready?(db).should be_true
      db.exec("DELETE FROM cql_schema_migrations WHERE version=20261031000002")
      JoobQUI::ControlPlane::Migrations.ready?(db).should be_false
    end
  end

  it "rolls each profile down from a new migrator and reapplies it without changing model mappings" do
    profiles = {
      {JOOBQ_DB, "JoobQUI::Migrations::", 13},
      {JoobQUI::ControlPlane::Records::SCHEMA, "JoobQUI::ControlPlane::Migrations::", 28},
    }
    profiles.each do |mapping, namespace, count|
      with_migration_database do |db|
        schema = mapping.bind(db)
        migrator = CQL::Migrator.new(schema, CQL::MigratorConfig.new(auto_sync: false, migration_namespace: namespace))
        columns = mapping.tables.transform_values { |table| table.columns.keys }
        migrator.up
        migrator = CQL::Migrator.new(mapping.bind(db), CQL::MigratorConfig.new(auto_sync: false, migration_namespace: namespace))
        migrator.down
        mapping.tables.transform_values { |table| table.columns.keys }.should eq(columns)
        db.query_all("SELECT tablename FROM pg_tables WHERE schemaname=current_schema()", as: String).should eq(["cql_schema_migrations"])
        migrator.applied_migrations.should be_empty
        migrator.up
        migrator.applied_migrations.size.should eq(count)
      end
    end
  end
end

describe "native transaction bindings" do
  it "checks readiness and migrates inside the caller transaction without committing it" do
    with_migration_database do |connection|
      connection.transaction do |transaction|
        JoobQUI::ControlPlane::Migrations.ready?(transaction).should be_false
        connection.scalar("SELECT 1").should eq(1)
        JoobQUI::ControlPlane::Migrations.run(transaction)
        JoobQUI::ControlPlane::Migrations.ready?(transaction).should be_true
        transaction.rollback
      end
      connection.query_one("SELECT to_regclass('cql_schema_migrations')::text", as: String?).should be_nil
    end
  end
end
