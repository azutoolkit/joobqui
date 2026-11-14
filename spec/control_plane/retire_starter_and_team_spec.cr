require "./support"

# Migration 20261112000002 (retire Starter and Team) must be safe to run again: OPERATIONS.md tells the operator to
# re-run it when old code wrote `tier='team'` back after the first run. The Team grant (two extra deployments) is
# made once per organization: the migration marks each organization it granted with an audit row (`control_audit`,
# no schema change) and skips Team rows that already carry one. The examples assert behaviour (the numbers on the
# rows), not the marker's name.
if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Migration RetireStarterAndTeam run again" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=4")
    ControlPlaneSpec::CP::Migrations.run(db)
    Spec.after_suite { db.close }

    # The migration's own `up` against the real control-plane database, as the migrator would run it.
    run_migration = -> do
      ControlPlaneSpec::CP::Migrations::RetireStarterAndTeam.new(ControlPlaneSpec::CP::Records::SCHEMA.bind(db)).up
    end

    # A legacy organization row as old code left it.
    legacy = ->(tier : String, max_users : Int32, max_deployments : Int32, sso : Bool, extra : Int32) do
      id = UUID.random
      db.exec("INSERT INTO organizations(id, slug, name) VALUES ($1, $2, 'Legacy')", id, "retire-#{id}")
      db.exec("INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, extra_deployments, sso_allowed, manual_override) VALUES ($1, $2, 'active', $3, $4, $5, $6, $7, false)",
        id, "cus_#{UUID.random.to_s.delete('-')}", tier, max_users, max_deployments, extra, sso)
      id
    end
    row = ->(id : UUID) do
      db.query_one("SELECT tier, max_users, max_deployments, extra_deployments, sso_allowed, max_instances FROM billing_accounts WHERE organization_id=$1", id, as: {String, Int32, Int32, Int32, Bool, Int32?})
    end
    # What old code does on any Stripe event: it writes the Team tier and its numbers back; the extras stay as they were.
    old_code_writes_team_back = ->(id : UUID) do
      db.exec("UPDATE billing_accounts SET tier='team', max_users=25, max_deployments=3, sso_allowed=true WHERE organization_id=$1", id)
    end
    old_code_writes_tier_back = ->(id : UUID) { db.exec("UPDATE billing_accounts SET tier='team' WHERE organization_id=$1", id) }

    it "pins the first run: Team becomes Pro with two extras, Starter becomes Pro without extras" do
      team = legacy.call("team", 25, 3, true, 0)
      starter = legacy.call("starter", 5, 1, false, 0)

      run_migration.call

      row.call(team).should eq({"pro", 0, 3, 2, false, 5})
      row.call(starter).should eq({"pro", 0, 1, 0, false, nil})
    end

    it "grants the Team extras once: a second run after old code rewrote the tier changes no number" do
      team = legacy.call("team", 25, 3, true, 0)

      run_migration.call
      first = row.call(team)
      first.should eq({"pro", 0, 3, 2, false, 5})

      old_code_writes_tier_back.call(team)
      run_migration.call

      row.call(team).should eq(first)
    end

    it "brings a Team row that old code wrote back (its tier numbers too) to Pro again without new extras" do
      team = legacy.call("team", 25, 3, true, 0)
      run_migration.call

      old_code_writes_team_back.call(team)
      run_migration.call
      row.call(team).should eq({"pro", 0, 3, 2, false, 5})

      # And once more: running it a third time is still a no-op.
      old_code_writes_team_back.call(team)
      run_migration.call
      row.call(team).should eq({"pro", 0, 3, 2, false, 5})
    end

    it "adds the two extras once to a Team row that already had extras granted by hand" do
      team = legacy.call("team", 25, 4, true, 1)

      run_migration.call
      row.call(team).should eq({"pro", 0, 4, 3, false, 5})

      old_code_writes_tier_back.call(team)
      run_migration.call
      row.call(team).should eq({"pro", 0, 4, 3, false, 5})
    end

    it "keeps the cap of 100 extra deployments, also on a second run" do
      near = legacy.call("team", 25, 100, true, 99)
      full = legacy.call("team", 25, 101, true, 100)

      run_migration.call
      row.call(near).should eq({"pro", 0, 101, 100, false, 5})
      row.call(full).should eq({"pro", 0, 101, 100, false, 5})

      old_code_writes_tier_back.call(near)
      old_code_writes_tier_back.call(full)
      run_migration.call
      row.call(near).should eq({"pro", 0, 101, 100, false, 5})
      row.call(full).should eq({"pro", 0, 101, 100, false, 5})
    end
  end
end
