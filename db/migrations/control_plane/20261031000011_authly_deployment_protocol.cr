module JoobQUI::ControlPlane::Migrations
  class AuthlyDeploymentProtocol < CQL::Migration(20261031000011_i64)
    def up
      schema.alter :licensed_deployments do
        add_column :auth_protocol, String, default: "legacy"
      end
      schema.exec("ALTER TABLE licensed_deployments ADD CONSTRAINT licensed_auth_protocol CHECK(auth_protocol IN ('legacy','authly'))")
    end

    def down
      schema.alter(:licensed_deployments) { drop_column :auth_protocol }
    end
  end
end
