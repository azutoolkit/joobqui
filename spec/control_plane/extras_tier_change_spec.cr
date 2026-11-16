require "./support"

# Issue #96 (decided: extras exist only on Pro). A tier change to Enterprise clears the extra deployments the
# organization was granted as a Pro: `extra_deployments` becomes 0, `max_deployments` is exactly Enterprise's own 100, and
# the change is audited as `platform.extra_deployments` with outcome `n->0`. Nothing else touches extras: a Pro
# organization that stays Pro (paid or not) keeps them, and a row without extras gets no audit row.
alias ExtrasTierL = JoobQUI::Licensing

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Extra deployments when the tier changes" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=4")
    ControlPlaneSpec::CP::Migrations.run(db)
    ledger = ExtrasTierL::Ledger.new(db)
    Spec.after_suite { db.close }

    # A billed organization on `tier`, as a Stripe event leaves it: returns its id, customer and subscription.
    subscribe = ->(tier : String, extras : Int32) do
      id = UUID.random
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      subscription = "sub_#{UUID.random.to_s.delete('-')}"
      db.exec("INSERT INTO organizations(id, slug, name) VALUES ($1, $2, 'Extras')", id, "extras-#{id}")
      ledger.attach_customer(id, customer)
      ledger.update(ExtrasTierL::Subscription.new(customer, subscription, "active", Time.utc + 30.days, true, tier))
      ledger.platform_set_extra_deployments(id, extras, "cli:platform") if extras > 0
      {id, customer, subscription}
    end
    # What a webhook or a reconcile hands `Ledger#update`.
    event = ->(entry : {UUID, String, String}, tier : String, eligible : Bool) do
      ExtrasTierL::Subscription.new(entry[1], entry[2], eligible ? "active" : "canceled", Time.utc + 30.days, eligible, tier)
    end
    stored = ->(id : UUID) { db.query_one("SELECT tier, extra_deployments, max_deployments FROM billing_accounts WHERE organization_id=$1", id, as: {String, Int32, Int32}) }
    audits = ->(id : UUID) { db.query_all("SELECT outcome FROM control_audit WHERE organization_id=$1 AND action='platform.extra_deployments' ORDER BY id", id, as: String) }

    it "clears the extras of a Pro organization that moves to Enterprise: exactly Enterprise's 100, audited 3->0" do
      org = subscribe.call("pro", 3)
      stored.call(org[0]).should eq({"pro", 3, 4})

      ledger.update(event.call(org, "enterprise", true))

      stored.call(org[0]).should eq({"enterprise", 0, 100})
      audits.call(org[0]).last.should eq("3->0")
      audits.call(org[0]).count("3->0").should eq(1)
    end

    it "keeps the cleared extras cleared and writes the audit row once when the Enterprise subscription is read again" do
      org = subscribe.call("pro", 3)

      ledger.update(event.call(org, "enterprise", true))
      ledger.update(event.call(org, "enterprise", true))

      stored.call(org[0]).should eq({"enterprise", 0, 100})
      audits.call(org[0]).count("3->0").should eq(1)
    end

    it "keeps the extras of a Pro organization that stays Pro through an update" do
      org = subscribe.call("pro", 3)

      ledger.update(event.call(org, "pro", true))

      stored.call(org[0]).should eq({"pro", 3, 4})
      audits.call(org[0]).should eq(["0->3"])
    end

    it "writes no extras audit row for an Enterprise organization without extras that updates again" do
      org = subscribe.call("enterprise", 0)

      ledger.update(event.call(org, "enterprise", true))
      ledger.update(event.call(org, "enterprise", true))

      stored.call(org[0]).should eq({"enterprise", 0, 100})
      audits.call(org[0]).should be_empty
    end

    it "writes no extras audit row when a Pro organization without extras moves to Enterprise" do
      org = subscribe.call("pro", 0)

      ledger.update(event.call(org, "enterprise", true))

      stored.call(org[0]).should eq({"enterprise", 0, 100})
      audits.call(org[0]).should be_empty
    end

    it "does not invent extras when an Enterprise organization moves to Pro" do
      org = subscribe.call("enterprise", 0)

      ledger.update(event.call(org, "pro", true))

      stored.call(org[0]).should eq({"pro", 0, 1})
      audits.call(org[0]).should be_empty
    end

    it "leaves the extras of a Pro organization whose subscription stops being paid: only a change of tier clears them" do
      org = subscribe.call("pro", 3)

      ledger.update(event.call(org, "pro", false))

      state = db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", org[0], as: String)
      state.should eq("unverified")
      stored.call(org[0]).should eq({"pro", 3, 4})
      audits.call(org[0]).should eq(["0->3"])
    end
  end
else
  STDERR.puts "Extra deployments tier-change specs skipped: set CONTROL_TEST_DATABASE_URL to an isolated database."
end
