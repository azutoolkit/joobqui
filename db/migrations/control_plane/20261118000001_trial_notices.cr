module JoobQUI::ControlPlane::Migrations
  # When the organization's admins were mailed that their 14-day trial ends in three days, and that it ended (NULL: not
  # yet). Each mail is claimed by setting its column, so two portal instances never both send it.
  class TrialNotices < CQL::Migration(20261118000001_i64)
    def up
      schema.exec("ALTER TABLE billing_accounts ADD COLUMN pro_trial_reminded_at TIMESTAMPTZ, ADD COLUMN pro_trial_ended_notified_at TIMESTAMPTZ")
    end

    def down
      schema.exec("ALTER TABLE billing_accounts DROP COLUMN pro_trial_reminded_at, DROP COLUMN pro_trial_ended_notified_at")
    end
  end
end
