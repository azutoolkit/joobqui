module JoobQUI::ControlPlane::Migrations
  # Starter and Team are no longer sold; Pro replaces them. A Starter organization becomes Pro (one deployment, no
  # single sign-on, unlimited seats: `max_users` 0 means unlimited). A Team organization becomes Pro with two more
  # extra deployments, so it keeps its three deployments but loses single sign-on; its soft instance limit stays 5.
  # A manual licence only changes its tier name: its numbers were chosen by hand. Tier names are matched without case
  # or surrounding spaces, as `Tier.from_wire?` read them. The order matters: the Team instance limit first, then manual rows, then Team, then
  # Starter, each on the tier name before it is rewritten.
  class RetireStarterAndTeam < CQL::Migration(20261112000002_i64)
    # The Team grant is made once per organization: the first grant writes a `migration.retire_team` audit row, and a
    # Team row that already has one (old code wrote `tier='team'` back) only becomes Pro again. Safe to run again.
    MARKER    = "migration.retire_team"
    MARK_TEAM = "INSERT INTO control_audit(organization_id, actor, action, outcome) SELECT b.organization_id, 'migration', '#{MARKER}', 'success' " \
                "FROM billing_accounts b WHERE lower(btrim(b.tier))='team' AND NOT EXISTS " \
                "(SELECT 1 FROM control_audit a WHERE a.organization_id=b.organization_id AND a.action='#{MARKER}') RETURNING organization_id"
    TEAM_EXTRAS = "CASE WHEN organization_id IN (SELECT organization_id FROM granted) THEN LEAST(extra_deployments + 2, 100) ELSE extra_deployments END"
    STATEMENTS  = [
      "UPDATE billing_accounts SET max_instances=COALESCE(max_instances, 5) WHERE lower(btrim(tier))='team'",
      "UPDATE billing_accounts SET tier='pro' WHERE lower(btrim(tier)) IN ('starter','team') AND manual_override",
      "WITH granted AS (#{MARK_TEAM}) UPDATE billing_accounts SET tier='pro', max_users=0, sso_allowed=false, " \
      "extra_deployments=#{TEAM_EXTRAS}, max_deployments=1 + #{TEAM_EXTRAS} WHERE lower(btrim(tier))='team'",
      "UPDATE billing_accounts SET tier='pro', max_users=0, max_deployments=1 + extra_deployments, sso_allowed=false WHERE lower(btrim(tier))='starter'",
      "ALTER TABLE billing_accounts ALTER COLUMN tier SET DEFAULT 'pro'",
      "ALTER TABLE billing_accounts ALTER COLUMN max_users SET DEFAULT 0",
    ]

    def up
      STATEMENTS.each { |statement| schema.exec(statement) }
    end

    # The rows stay Pro (the tier names are not restored); only the column defaults go back. The marker rows stay:
    # they are history, and they keep a later `up` from granting the Team extras twice.
    def down
      schema.exec("ALTER TABLE billing_accounts ALTER COLUMN max_users SET DEFAULT 5")
      schema.exec("ALTER TABLE billing_accounts ALTER COLUMN tier SET DEFAULT 'starter'")
    end
  end
end
