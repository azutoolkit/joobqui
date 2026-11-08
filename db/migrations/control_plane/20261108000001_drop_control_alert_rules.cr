module JoobQUI::ControlPlane::Migrations
  # The portal no longer keeps alert rules: alerting runs on the self-hosted server (`/api/v1/alerts`).
  class DropControlAlertRules < CQL::Migration(20261108000001_i64)
    def up
      # Raw SQL: the table is no longer in the schema mapping, so `schema.control_alert_rules.drop!` cannot name it.
      schema.exec("DROP TABLE IF EXISTS control_alert_rules")
    end

    def down
      schema.table :control_alert_rules do
        primary :id, UUID
        column :organization_id, UUID
        column :environment_id, UUID
        json :definition
        foreign_key [:organization_id, :environment_id], references: :environments, references_columns: [:organization_id, :id], name: "control_alert_rules_organization_id_environment_id_fkey"
        bigint :revision, default: 1
        json :observation, default: "{}"
        timestamp :observed_at, null: true, sql_type: :timestamptz
        index [:organization_id, :environment_id, :id], name: "control_alert_rules_scope"
      end
      schema.control_alert_rules.create!
    end
  end
end
