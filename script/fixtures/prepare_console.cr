# Provision the dedicated local console database; never target a production DB.
require "../../src/cli/control_plane_cli"

config = JoobQUI::ControlPlane::Configuration.new
uri = URI.parse(config.database_url)
raise "Local setup requires the dedicated loopback database" unless {"localhost", "127.0.0.1"}.includes?(uri.host) && uri.path == "/joobqui_local_issuer" && ENV["CRYSTAL_ENV"]? == "development"
DB.open(config.database_url) do |db|
  JoobQUI::ControlPlane::Migrations.run(db)
  JoobQUI::ControlPlane::CLI.bootstrap(db, "local-development", "Local development", "developer@example.test", "developer")
  org, account = db.query_one("SELECT o.id,a.id FROM organizations o JOIN organization_memberships m ON m.organization_id=o.id JOIN accounts a ON a.id=m.account_id WHERE o.slug='local-development' AND a.email='developer@example.test'", as: {UUID, Int64})
  db.exec("UPDATE accounts SET email_verified=true WHERE id=$1", account)
  env = db.query_one?("SELECT id FROM environments WHERE organization_id=$1 AND slug='local-workers'", org, as: UUID)
  unless env
    env = JoobQUI::ControlPlane::PostgresEnvironmentRegistration.new(db, config.box).create_verified(org, "local-workers", "Local queues and workflows", "operations-service", {connected: true, observed_at: Time.utc, reasons: ["private_operations_service"]}.to_json).id
  end
  path = File.join(ENV["LOCAL_CONSOLE_DIRECTORY"], "environment.json")
  File.write(path, {organization_id: org, environment_id: env}.to_json, perm: 0o600)
end
