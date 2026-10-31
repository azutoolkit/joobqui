require "../../src/joobqui"
require "../api/support"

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
      JOOBQ_DB.with_connection { |db| db.query_each("SELECT email, role FROM #{table}") { |rs| roles[rs.read(String)] = rs.read(String) } }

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
end
