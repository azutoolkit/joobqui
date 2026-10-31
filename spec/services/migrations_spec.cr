require "../../src/joobqui"
require "../api/support"
require "../support/migration_schema"

describe JoobQUI::Migrations do
  before_each do
    JoobQUI.migrate!
  end

  it "makes old accounts operators and the oldest active one an admin, defaults new rows to viewer, and can run twice" do
    table = "migration_check_#{Random.rand(1_000_000)}"
    JOOBQ_DB.exec("CREATE TABLE #{table} (id SERIAL PRIMARY KEY, email TEXT, active BOOLEAN NOT NULL DEFAULT TRUE)")
    begin
      JOOBQ_DB.exec("INSERT INTO #{table} (email, active) VALUES ('first', FALSE), ('second', TRUE)")
      2.times { JoobQUI::Migrations.add_role(table).each { |sql| JOOBQ_DB.exec(sql) } }
      JOOBQ_DB.exec("INSERT INTO #{table} (email) VALUES ('third')")

      roles = {} of String => String
      JOOBQ_DB.exec_query { |db| db.query_each("SELECT email, role FROM #{table}") { |rs| roles[rs.read(String)] = rs.read(String) } }

      roles.should eq({"first" => "operator", "second" => "admin", "third" => "viewer"})
    ensure
      JOOBQ_DB.exec("DROP TABLE #{table}")
    end
  end

  it "has put a role column on accounts, that new accounts fill with viewer" do
    tag = Random.rand(1_000_000)
    JoobQUI::AccountService.new.create("mig-#{tag}@example.com", "mig#{tag}", "Passw0rd!mig1")
    begin
      JoobQUI::AccountRecord.find_by!(email: "mig-#{tag}@example.com").access.should eq(JoobQUI::Api::Role::Viewer)
    ensure
      JoobQUI::AccountRecord.find_by(email: "mig-#{tag}@example.com").try(&.delete!)
    end
  end

  it "adopts the old self-hosted ledger without replaying role promotion or applying SaaS migrations" do
    JOOBQ_DB.exec_query do |connection|
      MigrationSchemaFixture.with_connection(connection) do |c|
        c.exec("CREATE TABLE accounts(id BIGSERIAL PRIMARY KEY,email VARCHAR(255) NOT NULL UNIQUE,password_hash VARCHAR(255) NOT NULL,username VARCHAR(100) NOT NULL,active BOOLEAN NOT NULL DEFAULT false,role VARCHAR(20) NOT NULL DEFAULT 'viewer',created_at TIMESTAMP NOT NULL DEFAULT now(),updated_at TIMESTAMP NOT NULL DEFAULT now())")
        c.exec("INSERT INTO accounts(id,email,password_hash,username,active,role) VALUES(42,'retained@example.test','old-password-hash','retained',true,'viewer')")
        c.exec("CREATE TABLE joobqui_migrations(version BIGINT PRIMARY KEY,name TEXT NOT NULL,applied_at TIMESTAMPTZ NOT NULL DEFAULT now())")
        c.exec("INSERT INTO joobqui_migrations(version,name) VALUES(20261023000001,'add_role_to_accounts')")
        2.times { JoobQUI::Migrations.run(c) }
        c.query_one("SELECT role FROM accounts WHERE id=42", as: String).should eq("viewer")
        c.query_one("SELECT password_hash FROM accounts WHERE id=42", as: String).should eq("old-password-hash")
        c.query_one("SELECT count(*) FROM cql_schema_migrations", as: Int64).should eq(10)
        c.query_one("SELECT count(*) FROM joobqui_migrations", as: Int64).should eq(10)
        c.query_one("SELECT to_regclass('organizations') IS NULL", as: Bool).should be_true
      end
    end
  end
end
