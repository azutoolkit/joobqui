module JoobQUI::ControlPlane::Migrations
  # Billing rows made by hand used fake Stripe customer ids (`cus_platform_creator`, `cus_override_<8>`), and the old
  # self-service sign-up wrote `cus_<24 hex>` with a 14-day "active" row and no subscription. Checkout reused those
  # ids and always failed. They become `manual:<organization>` placeholders, which `Ledger#customer` ignores and
  # Checkout replaces with a real customer; the sign-up rows also lose the access they were never sold.
  class ManualBillingPlaceholders < CQL::Migration(20261105000001_i64)
    def up
      schema.exec(<<-SQL)
        UPDATE billing_accounts SET customer_id = 'manual:' || organization_id::text
        WHERE manual_override = true AND (customer_id = 'cus_platform_creator' OR customer_id LIKE 'cus\\_override\\_%')
      SQL
      schema.exec(<<-SQL)
        UPDATE billing_accounts SET customer_id = 'manual:' || organization_id::text, state = 'unverified', paid_until = NULL, verified_at = NULL
        WHERE manual_override = false AND subscription_id IS NULL AND customer_id ~ '^cus_[0-9a-f]{24}$'
      SQL
    end

    # Data only: the fake ids are not restored (they collided and could never be charged).
    def down
    end
  end
end
