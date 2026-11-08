module JoobQUI::ControlPlane::Migrations
  # One-time codes that hand a self-hosted server its licence key after its admin signed in with JoobQ ("connect").
  # Only the code's hash is stored, and the licence key is sealed under a key derived from the code itself, so a copy
  # of this table cannot be redeemed or read. A code lives 60 seconds and works once.
  class LicensedEnrollmentCodes < CQL::Migration(20261108000002_i64)
    def up
      schema.table :licensed_enrollment_codes do
        primary :code_hash, String, auto_increment: false, sql_type: :text
        column :organization_id, UUID
        column :deployment_id, UUID
        text :challenge, sql_type: :text
        text :sealed_license, sql_type: :text
        timestamp :expires_at, sql_type: :timestamptz
        foreign_key [:organization_id, :deployment_id], references: :licensed_deployments, references_columns: [:organization_id, :id], on_delete: :cascade, name: "licensed_enrollment_codes_deployment_fkey"
        check_constraint "length(code_hash) = 64", name: "licensed_enrollment_codes_code_hash_check"
        check_constraint "length(challenge) = 43", name: "licensed_enrollment_codes_challenge_check"
        index [:expires_at], name: "licensed_enrollment_codes_expiry"
      end
      schema.licensed_enrollment_codes.create!
    end

    def down
      # Raw SQL: the table left the schema mapping (20261108000004 drops it).
      schema.exec("DROP TABLE IF EXISTS licensed_enrollment_codes")
    end
  end
end
