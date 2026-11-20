require "./support"

# The proof that a customer accepted the Terms (#124): one row per organization, Terms version and context, written once.
if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "CP::TermsAcceptances" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=4")
    ControlPlaneSpec::CP::Migrations.run(db)
    Spec.after_suite { db.close }

    organization = -> do
      id = UUID.random
      db.exec("INSERT INTO organizations(id, slug, name) VALUES ($1, $2, 'Terms')", id, "terms-#{id}")
      id
    end
    rows = ->(id : UUID) do
      db.query_all("SELECT terms_version, context, email, account_id FROM terms_acceptances WHERE organization_id=$1 ORDER BY context", id, as: {String, String, String?, Int64?})
    end
    audits = ->(id : UUID) { db.query_all("SELECT actor, outcome FROM control_audit WHERE organization_id=$1 AND action='terms.accept' ORDER BY id", id, as: {String, String}) }

    it "stores the version, the context, the address and the account, with the time the database gave it" do
      org = organization.call
      account = ControlPlaneSpec.account(db, "terms")
      db.transaction do |tx|
        ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "signup", account_id: account, email: "owner@example.test").should be_true
      end
      rows.call(org).should eq([{ControlPlaneSpec::CP::TERMS_VERSION, "signup", "owner@example.test", account}])
      db.query_one("SELECT accepted_at > now() - interval '1 minute' FROM terms_acceptances WHERE organization_id=$1", org, as: Bool).should be_true
    end

    it "audits the acceptance with the actor and no personal text" do
      org = organization.call
      account = ControlPlaneSpec.account(db, "terms")
      db.transaction { |tx| ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "signup", account_id: account, email: "owner@example.test") }
      audits.call(org).should eq([{"account:#{account}", "success"}])
      db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND (actor LIKE '%@%' OR action LIKE '%@%')", org, as: Int64).should eq(0)
    end

    it "records an acceptance once per organization, version and context, and audits it once" do
      org = organization.call
      db.transaction do |tx|
        ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "checkout", email: "a@example.test").should be_true
        ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "checkout", email: "b@example.test").should be_false
      end
      rows.call(org).should eq([{ControlPlaneSpec::CP::TERMS_VERSION, "checkout", "a@example.test", nil}])
      audits.call(org).should eq([{"stripe", "success"}])
    end

    it "keeps a sign-up and a checkout acceptance side by side, and a newer version beside an older one" do
      org = organization.call
      db.transaction do |tx|
        ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "signup").should be_true
        ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "checkout").should be_true
        ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "checkout", version: "2027-01-01").should be_true
      end
      db.query_one("SELECT count(*) FROM terms_acceptances WHERE organization_id=$1", org, as: Int64).should eq(3)
    end

    it "refuses a context it does not know and an organization that does not exist" do
      org = organization.call
      expect_raises(ArgumentError) { db.transaction { |tx| ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, org, "login") } }
      expect_raises(Exception, /foreign key/) { db.transaction { |tx| ControlPlaneSpec::CP::TermsAcceptances.record(tx.connection, UUID.random, "signup") } }
      rows.call(org).should be_empty
    end

    it "is undone by the migration's down" do
      ControlPlaneSpec::CP::Migrations::TermsAcceptances.new(ControlPlaneSpec::CP::Records::SCHEMA.bind(db)).down
      db.query_one("SELECT to_regclass('terms_acceptances') IS NULL", as: Bool).should be_true
      ControlPlaneSpec::CP::Migrations::TermsAcceptances.new(ControlPlaneSpec::CP::Records::SCHEMA.bind(db)).up
      db.query_one("SELECT to_regclass('terms_acceptances') IS NOT NULL", as: Bool).should be_true
    end
  end
end
