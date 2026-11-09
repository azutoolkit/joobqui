# Provision the dedicated local console database; never target a production DB.
require "../../src/cli/control_plane_cli"

config = JoobQUI::ControlPlane::Configuration.new
uri = URI.parse(config.database_url)
raise "Local setup requires the dedicated loopback database" unless {"localhost", "127.0.0.1"}.includes?(uri.host) && uri.path == "/joobqui_local_issuer" && ENV["CRYSTAL_ENV"]? == "development"

identity_settings = JoobQUI::Identity::Settings.new
selfhost_origin = ENV["LOCAL_SELFHOST_ORIGIN"]? || "https://localhost:4444"

DB.open(config.database_url) do |db|
  JoobQUI::ControlPlane::Migrations.run(db)
  JoobQUI::ControlPlane::CLI.bootstrap(db, "local-development", "Local development", "developer@example.test", "developer")
  org, account = db.query_one(
    "SELECT o.id, a.id FROM organizations o JOIN organization_memberships m ON m.organization_id=o.id JOIN accounts a ON a.id=m.account_id WHERE o.slug='local-development' AND a.email='developer@example.test'",
    as: {UUID, Int64}
  )
  db.exec("UPDATE accounts SET email_verified=true, platform_admin=true WHERE id=$1", account)

  paid_until = Time.utc + 365.days
  db.exec(
    "INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, verified_at) " \
    "VALUES($1, 'cus_local_dev', 'active', 'enterprise', 0, 100, true, true, $2, now()) " \
    "ON CONFLICT (organization_id) DO UPDATE SET state='active', tier='enterprise', max_users=0, max_deployments=100, sso_allowed=true, manual_override=true, paid_until=$2, verified_at=now()",
    org,
    paid_until
  )

  secret = Random::Secure.hex(32)
  secret_hash = OpenSSL::Digest.new("SHA256").update(secret).final.hexstring
  existing_dep = db.query_one?(
    "SELECT id FROM licensed_deployments WHERE organization_id=$1 AND origin=$2",
    org,
    selfhost_origin,
    as: UUID
  )
  dep_id = existing_dep || UUID.random
  if existing_dep
    db.exec(
      "UPDATE licensed_deployments SET secret_hash=$2, disabled_at=NULL, name='Local Self-Hosted', created_at=now() WHERE id=$1",
      dep_id,
      secret_hash
    )
  else
    db.exec(
      "INSERT INTO licensed_deployments(id, organization_id, origin, secret_hash, auth_protocol, name) VALUES($1, $2, $3, $4, 'authly', 'Local Self-Hosted')",
      dep_id,
      org,
      selfhost_origin,
      secret_hash
    )
  end

  claims = JoobQUI::Licensing::EntitlementClaims.new(
    iss: identity_settings.issuer,
    org: org.to_s,
    cid: dep_id.to_s,
    origin: selfhost_origin,
    tier: "enterprise",
    max_users: 0,
    max_deployments: 100,
    sso_allowed: true,
    iat: Time.utc.to_unix,
    exp: paid_until.to_unix
  )
  license_token = JoobQUI::Licensing::SmartToken.mint(
    claims,
    secret,
    identity_settings.signing_key,
    identity_settings.key_id
  )

  # The deployment's JoobQ Pro key, signed with the local Pro signing key script/dev-console generates (the portal
  # signs check-in renewals with the same one). nil without that key: the stack then runs Core only.
  pro_token = JoobQUI::Licensing::ProIssuer.from_env.try(&.mint_paid(org.to_s, dep_id.to_s, "enterprise", 100, paid_until, 365, 0))

  path = File.join(ENV["LOCAL_CONSOLE_DIRECTORY"], "environment.json")
  File.write(
    path,
    {
      organization_id: org,
      deployment_id:   dep_id,
      origin:          selfhost_origin,
      license_token:   license_token,
      pro_token:       pro_token,
    }.to_json,
    perm: 0o600
  )
end
