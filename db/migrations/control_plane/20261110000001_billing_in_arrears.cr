module JoobQUI::ControlPlane::Migrations
  # Whether `paid_until` is the end of a grace period (a renewal that failed) rather than of a paid period. A Pro key
  # may outlive a paid period by the grace days, so that a failed renewal does not switch Pro off at once; during the
  # grace itself that allowance is already spent, and adding it again made a Pro key run twice the grace.
  class BillingInArrears < CQL::Migration(20261110000001_i64)
    def up
      schema.exec("ALTER TABLE billing_accounts ADD COLUMN in_arrears BOOLEAN NOT NULL DEFAULT false")
    end

    def down
      schema.exec("ALTER TABLE billing_accounts DROP COLUMN in_arrears")
    end
  end
end
