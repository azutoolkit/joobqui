require "./foundation_spec"
require "../support/migration_schema"

module CQLMigrationSpec
  class Adopted < CQL::Migration(20990101000001)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      raise "An applied migration must never execute again"
    end
  end

  class CreatesTable < CQL::Migration(20990101000002)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec("CREATE TABLE cql_atomic_probe (id INTEGER)")
    end
  end

  class Fails < CQL::Migration(20990101000003)
    include JoobQUI::DatabaseMigrations::ForwardOnly

    def up
      schema.exec("CREATE TABLE cql_failed_probe (id INTEGER)")
      raise "deliberate migration failure"
    end
  end

  def self.with_schema(db : DB::Database, &)
    db.using_connection { |connection| MigrationSchemaFixture.with_connection(connection) { |c| yield c } }
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Native CQL migration transition" do
    db = DB.open(url)
    Spec.after_suite { db.close }

    it "registers native versioned classes without running another profile's migrations" do
      CQLMigrationSpec.with_schema(db) do |c|
        JoobQUI::DatabaseMigrations.run(c, CP::Migrations.catalog)
        c.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(8)
        c.query_one("SELECT count(*) FROM joobqui_migrations", as: Int64).should eq(8)
        c.query_one("SELECT count(*) FROM cql_schema_migrations WHERE name LIKE 'JoobQUI::ControlPlane::Migrations::%'", as: Int64).should eq(8)
        c.query_one("SELECT to_regclass('cql_atomic_probe') IS NULL", as: Bool).should be_true
      end
    end

    it "serializes concurrent first installs without mutating CQL's global registry" do
      CQLMigrationSpec.with_schema(db) do |owner|
        namespace = owner.query_one("SELECT current_schema()", as: String)
        done = Channel(Exception?).new
        4.times do
          spawn do
            db.using_connection do |connection|
              previous = connection.query_one("SHOW search_path", as: String)
              begin
                connection.exec("SELECT set_config('search_path',$1,false)", namespace)
                JoobQUI::DatabaseMigrations.run(connection, CP::Migrations.catalog)
              ensure
                connection.exec("SELECT set_config('search_path',$1,false)", previous)
              end
            end
            done.send(nil)
          rescue error
            done.send(error)
          end
        end
        4.times { done.receive.should be_nil }
        owner.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(8)
        owner.query_one("SELECT count(*) FROM joobqui_migrations", as: Int64).should eq(8)
      end
    end

    it "adopts old versions without executing their code and preserves compatibility history" do
      CQLMigrationSpec.with_schema(db) do |c|
        c.exec("CREATE TABLE joobqui_migrations(version BIGINT PRIMARY KEY,name TEXT NOT NULL,applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
        c.exec("INSERT INTO joobqui_migrations(version,name) VALUES ($1,'historical-name')", CQLMigrationSpec::Adopted.version)
        migrations = [CQLMigrationSpec::Adopted] of CQL::BaseMigration.class
        2.times { JoobQUI::DatabaseMigrations.run(c, migrations) }
        c.query_one("SELECT name FROM cql_schema_migrations", as: String).should eq(CQLMigrationSpec::Adopted.name)
        c.query_one("SELECT name FROM joobqui_migrations", as: String).should eq("historical-name")
        schema = CQL::Schema.new(:history, url, CQL::Adapter::Postgres, source: JoobQUI::DatabaseMigrations::BorrowedConnection.new(c))
        native = JoobQUI::DatabaseMigrations::ScopedMigrator.new(schema, migrations)
        native.applied_migrations.map(&.version).should eq([CQLMigrationSpec::Adopted.version])
      end
    end

    it "rolls back the batch, native records and compatibility bridge on failure" do
      CQLMigrationSpec.with_schema(db) do |c|
        migrations = [CQLMigrationSpec::CreatesTable, CQLMigrationSpec::Fails] of CQL::BaseMigration.class
        expect_raises(Exception, "deliberate migration failure") { JoobQUI::DatabaseMigrations.run(c, migrations) }
        %w[cql_atomic_probe cql_failed_probe cql_schema_migrations joobqui_migrations].each do |table|
          c.query_one("SELECT to_regclass($1) IS NULL", table, as: Bool).should be_true
        end
      end
    end

    it "upgrades a pre-CQL control database without changing accounts or sealed credentials" do
      CQLMigrationSpec.with_schema(db) do |c|
        {{ read_file("#{__DIR__}/../fixtures/migrations/pre_cql_schema.sql") }}.split(';').each { |sql| c.exec(sql) unless sql.strip.empty? }
        c.exec("CREATE TABLE joobqui_migrations(version BIGINT PRIMARY KEY,name TEXT NOT NULL,applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
        c.exec("INSERT INTO joobqui_migrations(version,name) VALUES (20261030000001,'control_plane_v1')")
        org, env = UUID.random, UUID.random
        box = CP::SecretBox.new("retained:#{KEY}")
        sealed = box.seal("rediss://fixture:password@customer.example", Tenancy::Scope.new(org, env))
        c.exec("INSERT INTO accounts(id,email,username,password_hash,active) VALUES (42,'upgrade@example.test','upgrade','retained-hash',true)")
        c.exec("INSERT INTO organizations(id,slug,name) VALUES ($1,'upgrade','Upgrade')", org)
        c.exec("INSERT INTO environments(id,organization_id,slug,name,sealed_credentials) VALUES ($1,$2,'prod','Production',$3)", env, org, sealed)
        2.times { JoobQUI::DatabaseMigrations.run(c, CP::Migrations.catalog) }
        c.query_one("SELECT password_hash FROM accounts WHERE id=42", as: String).should eq("retained-hash")
        restored = c.query_one("SELECT sealed_credentials FROM environments WHERE id=$1", env, as: String)
        restored.should eq(sealed)
        box.open(restored, Tenancy::Scope.new(org, env)).should contain("customer.example")
        c.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(8)
        c.query_one("SELECT mfa_enabled=false AND email_verified=true FROM accounts WHERE id=42", as: Bool).should be_true
      end
    end
  end
end
