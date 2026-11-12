module JoobQUI::ControlPlane::Migrations
  # Deployments an operator granted beyond what the tier includes (Pro: extra production deployments, added by hand).
  # `max_deployments` stays the effective limit every reader uses: it is the tier's plus this number.
  class BillingExtraDeployments < CQL::Migration(20261112000001_i64)
    def up
      schema.exec("ALTER TABLE billing_accounts ADD COLUMN extra_deployments INTEGER NOT NULL DEFAULT 0 CHECK (extra_deployments BETWEEN 0 AND 100)")
    end

    # Rolling back loses the grant: the older code resets `max_deployments` to the tier's at the next re-read.
    def down
      schema.exec("ALTER TABLE billing_accounts DROP COLUMN extra_deployments")
    end
  end
end
