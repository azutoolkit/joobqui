require "./support"

# The funnel query (script/funnel.sql) against the migrated schema: each stage counts what the plan says it counts
# (docs/strategy/marketing-factory-plan.md, section 2), and a renamed column or a changed billing state fails here
# before it fails a Monday report. The database is shared with the other specs, so every expectation is the difference
# the scenario makes, not a total.
if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "script/funnel.sql" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=4")
    ControlPlaneSpec::CP::Migrations.run(db)
    Spec.after_suite { db.close }

    # The file as psql runs it, with its two psql variables turned into parameters.
    sql = File.read("script/funnel.sql").gsub(":'week_start'", "$1").gsub(":'exclude_slugs'", "$2").rstrip.rchop(';')
    # The Monday (UTC) the last complete week started on, and that moment as an expression for the scenario's rows.
    week = db.query_one("SELECT (date_trunc('week', now() AT TIME ZONE 'UTC')::date - 7)::text", as: String)
    start = "(('#{week}'::date)::timestamp AT TIME ZONE 'UTC')"
    report = ->(exclude : String) { JSON.parse(db.query_one("SELECT doc::text FROM (#{sql}) AS q(doc)", week, exclude, as: String)) }
    counts = ->(doc : JSON::Any, part : String) { doc[part].as_h.transform_values(&.as_i64) }
    change = ->(before : Hash(String, Int64), after : Hash(String, Int64)) { after.to_h { |name, value| {name, value - before[name]} } }

    it "counts each stage once, for customer organizations only" do
      tag = UUID.random.to_s[0, 8]
      ids = %w[alpha beta gamma delta epsilon foxtrot internal listed].to_h { |name| {name, UUID.random} }
      slug = ->(name : String) { "#{name}-#{tag}" }
      before = report.call(slug.call("listed"))

      # alpha: everything in the reported week. beta: an older organization whose trial started in the week and has no
      # server. gamma: signed up, nothing else. delta: paying for 95 days. epsilon: paid once, lapsed. foxtrot: licensed
      # by hand, with a server that has no workers yet. internal: ours (a platform admin belongs to it). listed: named
      # in exclude_slugs.
      {
        "alpha"    => "#{start} + interval '1 day'",
        "beta"     => "#{start} - interval '10 days'",
        "gamma"    => "#{start} + interval '2 days'",
        "delta"    => "now() - interval '100 days'",
        "epsilon"  => "now() - interval '60 days'",
        "foxtrot"  => "#{start} + interval '3 days'",
        "internal" => "#{start} + interval '1 day'",
        "listed"   => "#{start} + interval '1 day'",
      }.each do |name, created|
        db.exec("INSERT INTO organizations(id, slug, name, created_at) VALUES ($1, $2, $2, #{created})", ids[name], slug.call(name))
      end
      owner = db.query_one("INSERT INTO accounts(email, username, password_hash, platform_admin) VALUES ($1, 'owner', 'unused', true) RETURNING id", "#{UUID.random}@example.test", as: Int64)
      db.exec("INSERT INTO organization_memberships(organization_id, account_id, role) VALUES ($1, $2, 'admin')", ids["internal"], owner)

      billing = ->(name : String, subscription : Bool, state : String, paid_until : String, by_hand : Bool, trial : String?, trial_until : String?, extras : Int32) do
        db.exec(
          "INSERT INTO billing_accounts(organization_id, customer_id, subscription_id, state, paid_until, manual_override, pro_trial_issued_at, trial_until, extra_deployments) " \
          "VALUES ($1, $2, $3, $4, #{paid_until}, $5, #{trial || "NULL"}, #{trial_until || "NULL"}, $6)",
          ids[name], "cus_#{name}_#{tag}", subscription ? "sub_#{name}_#{tag}" : nil, state, by_hand, extras)
      end
      billing.call("alpha", true, "active", "now() + interval '20 days'", false, "#{start} + interval '1 day'", nil, 0)
      billing.call("beta", false, "active", "now() + interval '5 days'", false, "#{start} + interval '1 day'", "now() + interval '5 days'", 0)
      billing.call("delta", true, "active", "now() + interval '10 days'", false, nil, nil, 2)
      billing.call("epsilon", true, "unpaid", "now() - interval '5 days'", false, nil, nil, 0)
      billing.call("foxtrot", false, "active", "now() + interval '80 days'", true, nil, nil, 0)
      billing.call("internal", false, "active", "now() + interval '5 days'", false, "#{start} + interval '1 day'", "now() + interval '5 days'", 0)

      servers = {} of String => UUID
      {
        "alpha"    => {"#{start} + interval '2 days'", "now()"},
        "delta"    => {"now() - interval '99 days'", "now() - interval '1 day'"},
        "epsilon"  => {"now() - interval '59 days'", "now() - interval '20 days'"},
        "foxtrot"  => {"#{start} + interval '4 days'", "now()"},
        "internal" => {"#{start} + interval '2 days'", "now()"},
      }.each do |name, times|
        servers[name] = UUID.random
        db.exec("INSERT INTO licensed_deployments(id, organization_id, origin, secret_hash, created_at, last_heartbeat_at) VALUES ($1, $2, $3, $4, #{times[0]}, #{times[1]})",
          servers[name], ids[name], "https://#{slug.call(name)}.example.test", "0" * 64)
      end

      usage = ->(name : String, workers : Int32, reported : String) do
        db.exec("INSERT INTO pro_usage_reports(organization_id, deployment_id, instance_id, worker_count, reported_at) VALUES ($1, $2, 'i1', $3, #{reported})", ids[name], servers[name], workers)
      end
      usage.call("alpha", 0, "#{start} + interval '2 days'") # a check-in with no workers is not stage 6
      usage.call("alpha", 3, "#{start} + interval '3 days'")
      usage.call("delta", 5, "now() - interval '80 days'") # delta ran workers long before the week
      usage.call("delta", 5, "#{start} + interval '3 days'")
      usage.call("foxtrot", 0, "#{start} + interval '4 days'") # connected, and no worker yet: stage 5, not stage 6
      usage.call("internal", 9, "#{start} + interval '3 days'")

      audit = ->(name : String, actor : String, action : String, outcome : String, created : String) do
        db.exec("INSERT INTO control_audit(organization_id, actor, action, outcome, created_at) VALUES ($1, $2, $3, $4, #{created})", ids[name], actor, action, outcome)
      end
      audit.call("alpha", "stripe", "billing.subscription:sub_alpha_#{tag}", "active", "#{start} + interval '4 days'")
      audit.call("alpha", "account:1", "billing.checkout", "success", "#{start} + interval '4 days'") # opening a checkout is not a payment
      audit.call("delta", "stripe", "billing.subscription:sub_delta_#{tag}", "active", "now() - interval '95 days'")
      audit.call("delta", "stripe", "billing.subscription:sub_delta_#{tag}", "renewing", "#{start} + interval '2 days'")
      audit.call("delta", "stripe", "billing.subscription:sub_delta_#{tag}", "active", "#{start} + interval '3 days'")   # a renewal is not a first payment
      audit.call("gamma", "stripe", "billing.subscription:sub_gamma_#{tag}", "past_due", "#{start} + interval '4 days'") # a subscription that never became active is not a payment
      audit.call("epsilon", "stripe", "billing.subscription:sub_epsilon_#{tag}", "active", "now() - interval '50 days'")
      audit.call("epsilon", "stripe", "billing.subscription:sub_epsilon_#{tag}", "unpaid", "now() - interval '5 days'")

      after = report.call(slug.call("listed"))
      change.call(counts.call(before, "reached"), counts.call(after, "reached")).should eq({
        "signup" => 3, "trial" => 2, "connected" => 2, "active" => 1, "paid" => 1,
      })
      change.call(counts.call(before, "now"), counts.call(after, "now")).should eq({
        "organizations" => 6, "trials_running" => 1, "trials_stalled" => 1, "paying" => 2, "paying_30_days" => 1,
        "paying_90_days" => 1, "lapsed" => 1, "granted_by_hand" => 1, "extra_deployments" => 2,
        "servers_checked_in_7_days" => 3,
      })

      # Without the list, the listed organization is a customer like any other.
      unlisted = report.call("")
      (counts.call(unlisted, "reached")["signup"] - counts.call(after, "reached")["signup"]).should eq(1)
      (counts.call(unlisted, "now")["organizations"] - counts.call(after, "now")["organizations"]).should eq(1)
    end

    it "reports the week it was asked for, Monday to Monday" do
      doc = report.call("")
      doc["week_start"].as_s.should eq(week)
      doc["week_end"].as_s.should eq(db.query_one("SELECT ($1::date + 7)::text", week, as: String))
    end

    it "selects counts and nothing else" do
      doc = report.call("")
      doc.as_h.keys.should eq(%w[week_start week_end reached now])
      (counts.call(doc, "reached").keys + counts.call(doc, "now").keys).size.should eq(15)
    end
  end
end
