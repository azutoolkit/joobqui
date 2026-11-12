module JoobQUI::ControlPlane::Migrations
  # Starter and Team are no longer sold; Pro replaces them. A Starter organization becomes Pro (one deployment, no
  # single sign-on, unlimited seats: `max_users` 0 means unlimited). A Team organization becomes Pro with two more
  # extra deployments, so it keeps its three deployments but loses single sign-on; its soft instance limit stays 5.
  # A manual licence only changes its tier name: its numbers were chosen by hand. Tier names are matched without case
  # or surrounding spaces, as `Tier.from_wire?` read them. The order matters: the Team instance limit first, then manual rows, then Team, then
  # Starter, each on the tier name before it is rewritten.
  class RetireStarterAndTeam < CQL::Migration(20261112000002_i64)
    STATEMENTS = [
      "UPDATE billing_accounts SET max_instances=COALESCE(max_instances, 5) WHERE lower(btrim(tier))='team'",
      "UPDATE billing_accounts SET tier='pro' WHERE lower(btrim(tier)) IN ('starter','team') AND manual_override",
      "UPDATE billing_accounts SET tier='pro', max_users=0, sso_allowed=false, extra_deployments=LEAST(extra_deployments + 2, 100), " \
      "max_deployments=1 + LEAST(extra_deployments + 2, 100) WHERE lower(btrim(tier))='team'",
      "UPDATE billing_accounts SET tier='pro', max_users=0, max_deployments=1 + extra_deployments, sso_allowed=false WHERE lower(btrim(tier))='starter'",
      "ALTER TABLE billing_accounts ALTER COLUMN tier SET DEFAULT 'pro'",
      "ALTER TABLE billing_accounts ALTER COLUMN max_users SET DEFAULT 0",
    ]

    def up
      STATEMENTS.each { |statement| schema.exec(statement) }
    end

    # The rows stay Pro (the tier names are not restored); only the column defaults go back.
    def down
      schema.exec("ALTER TABLE billing_accounts ALTER COLUMN max_users SET DEFAULT 5")
      schema.exec("ALTER TABLE billing_accounts ALTER COLUMN tier SET DEFAULT 'starter'")
    end
  end
end
