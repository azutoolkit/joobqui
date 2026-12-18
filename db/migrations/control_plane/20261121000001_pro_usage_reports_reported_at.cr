module JoobQUI::ControlPlane::Migrations
  # `Maintenance#sweep` deletes `pro_usage_reports` rows by age (`reported_at < now() - 90 days ORDER BY reported_at`),
  # which the (deployment_id, reported_at) index cannot serve: without this one every sweep would scan and sort the table.
  #
  # A plain `CREATE INDEX`, inside CQL's DDL transaction: it blocks writes to the table (check-ins) while it builds.
  # CQL can run a migration outside that transaction (`disable_ddl_transaction!`, for `CREATE INDEX CONCURRENTLY`), but
  # `Migrations.run` also migrates inside a caller's transaction (spec/db/migrations_spec.cr), where CONCURRENTLY is refused.
  class ProUsageReportsReportedAt < CQL::Migration(20261121000001_i64)
    def up
      schema.alter :pro_usage_reports do
        add_index [:reported_at], name: :pro_usage_reports_reported_at
      end
    end

    def down
      schema.alter :pro_usage_reports do
        drop_index :pro_usage_reports_reported_at
      end
    end
  end
end
