module JoobQUI::ControlPlane::Migrations
  # When the organization's 14-day trial ends (NULL: no trial, or it turned into a paid subscription). A trial is a
  # licence with an end date: the server connects and checks in like a paid one, so it is counted and can be revoked.
  class TrialUntil < CQL::Migration(20261122000002_i64)
    def up
      schema.exec("ALTER TABLE billing_accounts ADD COLUMN trial_until TIMESTAMPTZ")
    end

    def down
      schema.exec("ALTER TABLE billing_accounts DROP COLUMN trial_until")
    end
  end
end
