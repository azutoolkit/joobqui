module JoobQUI::ControlPlane::Migrations
  # When an account accepted the Terms of Service at sign-up, and which version (their effective date). NULL for
  # accounts made before this, and for those the platform creates (the command line, single sign-on).
  class TermsAcceptance < CQL::Migration(20261122000001_i64)
    def up
      schema.exec("ALTER TABLE accounts ADD COLUMN terms_accepted_at TIMESTAMPTZ, ADD COLUMN terms_version TEXT")
    end

    def down
      schema.exec("ALTER TABLE accounts DROP COLUMN terms_accepted_at, DROP COLUMN terms_version")
    end
  end
end
