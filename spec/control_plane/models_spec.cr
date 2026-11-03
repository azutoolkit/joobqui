require "spec"
require "../../src/models/control_plane"
require "../../src/services/control_plane/migrations"

module ControlModelSpec
  alias R = JoobQUI::ControlPlane::Records

  def self.seed(c : DB::Connection)
    org, env = UUID.random, UUID.random
    account = c.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'cql','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
    R::Organization.insert(c).values(id: org.to_s, slug: "cql-#{org}", name: "CQL").commit
    R::OrganizationMembership.insert(c).values(organization_id: org.to_s, account_id: account, role: "admin").commit
    R::Environment.insert(c).values(id: env.to_s, organization_id: org.to_s, slug: "prod", name: "Production", sealed_credentials: "sealed", probe_summary: %({"connected":true})).commit
    {org, env, account}
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "CQL control-plane models" do
    db = DB.open(url)
    Spec.after_suite { db.close }
    JoobQUI::ControlPlane::Migrations.run(db)

    it "maps every migrated column without adding or changing primary keys" do
      ControlModelSpec::R::SCHEMA.tables.each do |name, table|
        columns = db.query_all("SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name=$1", name.to_s, as: String)
        table.columns.keys.map(&.to_s).sort.should eq(columns.sort)
      end
      db.query_all("SELECT a.attname FROM pg_index i JOIN pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=ANY(i.indkey) WHERE i.indrelid='organization_memberships'::regclass AND i.indisprimary ORDER BY a.attnum", as: String).should eq(["organization_id", "account_id"])
    end

    it "round-trips native UUIDs, JSONB, nullable values and database defaults for every model" do
      db.transaction do |tx|
        c = tx.connection
        org, env, account = ControlModelSpec.seed(c)
        identity = ControlModelSpec::R::Account.on(c).where(id: account).first!
        identity.username.should eq("cql")
        identity.active.should be_true
        identity.email_verified.should be_true
        identity.mfa_enabled.should be_false
        org_record = ControlModelSpec::R::Organization.on(c).where(id: org.to_s).first!
        org_record.id!.should eq(org)
        org_record.settings_revision.should eq(1)
        environment = ControlModelSpec::R::Environment.on(c).where { id == env }.first!
        environment.organization_id.should eq(org)
        environment.probe_summary["connected"].as_bool.should be_true
        environment.credential_revision.should eq(1)
        membership = ControlModelSpec::R::OrganizationMembership.on(c).where(organization_id: org.to_s, account_id: account).first!
        membership.key.should eq({org, account})

        ControlModelSpec::R::BillingAccount.insert(c).values(organization_id: org.to_s, customer_id: "cus_#{org}").commit
        billing = ControlModelSpec::R::BillingAccount.on(c).where(organization_id: org.to_s).first!
        billing.id!.should eq(org)
        billing.organization_id.should eq(org)
        billing.subscription_id.should be_nil
        billing.financial_hold.should be_false
        billing.state.should eq("unverified")
        event_id = "evt_#{org}"
        ControlModelSpec::R::BillingEvent.insert(c).values(event_id: event_id).commit
        ControlModelSpec::R::BillingEvent.on(c).where(event_id: event_id).first!.event_id.should eq(event_id)

        rule = UUID.random
        ControlModelSpec::R::ControlAlertRule.insert(c).values(id: rule.to_s, organization_id: org.to_s, environment_id: env.to_s, definition: %({"enabled":true})).commit
        alert = ControlModelSpec::R::ControlAlertRule.on(c).where(id: rule.to_s).first!
        alert.definition["enabled"].as_bool.should be_true
        alert.observation.as_h.should be_empty
        alert.observed_at.should be_nil
        ControlModelSpec::R::ControlAudit.insert(c).values(organization_id: org.to_s, actor: "spec", action: "cql.test", outcome: "success", environment_id: env.to_s).commit
        audit = ControlModelSpec::R::ControlAudit.on(c).where(organization_id: org.to_s).first!
        audit.id!.should be_a(Int64)
        audit.environment_id.should eq(env)
        audit.job_id.should be_nil

        expires = Time.utc + 1.hour
        session_hash, browser_hash, token_hash = Random::Secure.hex(32), Random::Secure.hex(32), Random::Secure.hex(32)
        ControlModelSpec::R::ControlSession.insert(c).values(token_hash: session_hash, account_id: account, expires_at: expires).commit
        ControlModelSpec::R::ControlSession.on(c).where(token_hash: session_hash).first!.token_hash.should eq(session_hash)
        ControlModelSpec::R::ControlBrowserSession.insert(c).values(token_hash: browser_hash, source_token_hash: session_hash, account_id: account, expires_at: expires).commit
        browser = ControlModelSpec::R::ControlBrowserSession.on(c).where(token_hash: browser_hash).first!
        browser.organization_id.should be_nil
        browser.environment_id.should be_nil
        browser.source_token_hash.should eq(session_hash)
        ControlModelSpec::R::ControlToken.insert(c).values(token_hash: token_hash, organization_id: org.to_s, account_id: account).commit
        token = ControlModelSpec::R::ControlToken.on(c).where { |columns| columns.token_hash == token_hash }.first!
        token.id!.should eq(token_hash)
        token.management_id.should_not eq(UUID.empty)
        token.expires_at.should be_nil
        bucket = "cql:#{org}"
        ControlModelSpec::R::ControlRateLimit.insert(c).values(bucket: bucket, starts_at: Time.utc, requests: 1_i64).commit
        ControlModelSpec::R::ControlRateLimit.on(c).where(bucket: bucket).first!.bucket.should eq(bucket)

        request, lease = UUID.random, UUID.random
        ControlModelSpec::R::IdempotencyKey.insert(c).values(id: request.to_s, organization_id: org.to_s, environment_id: env.to_s, operation: "enqueue", key: "one", fingerprint: "a" * 64, lease_token: lease.to_s).commit
        idempotency = ControlModelSpec::R::IdempotencyKey.on(c).where(id: request.to_s).first!
        idempotency.lease_token.should eq(lease)
        idempotency.state.should eq("processing")
        idempotency.response_status.should be_nil
        idempotency.response_body.should be_nil
        idempotency.expires_at.should be > idempotency.lease_until

        deployment = UUID.random
        ControlModelSpec::R::LicensedDeployment.insert(c).values(id: deployment.to_s, organization_id: org.to_s, origin: "https://example.test", secret_hash: "b" * 64).commit
        ControlModelSpec::R::LicensedDeployment.on(c).where(id: deployment.to_s).first!.disabled_at.should be_nil
        code_hash, access_hash = Random::Secure.hex(32), Random::Secure.hex(32)
        ControlModelSpec::R::LicensedOauthCode.insert(c).values(code_hash: code_hash, organization_id: org.to_s, deployment_id: deployment.to_s, account_id: account, browser_hash: browser_hash, challenge: "c" * 43, expires_at: expires).commit
        code = ControlModelSpec::R::LicensedOauthCode.on(c).where(code_hash: code_hash).first!
        code.code_hash.should eq(code_hash)
        code.deployment_id.should eq(deployment)
        ControlModelSpec::R::LicensedAccessToken.insert(c).values(token_hash: access_hash, organization_id: org.to_s, deployment_id: deployment.to_s, account_id: account, browser_hash: browser_hash, expires_at: expires).commit
        access = ControlModelSpec::R::LicensedAccessToken.on(c).where(token_hash: access_hash).first!
        access.token_hash.should eq(access_hash)
        access.revoked_at.should be_nil

        client_id, ext_id = UUID.random, UUID.random
        ControlModelSpec::R::AuthlyClient.insert(c).values(id: client_id.to_s, name: "ci", secret_hash: "d" * 64, organization_id: org.to_s, environment_id: env.to_s, account_id: account, scopes: "console:read").commit
        client = ControlModelSpec::R::AuthlyClient.on(c).where(id: client_id.to_s).first!
        client.id!.should eq(client_id)
        client.revision.should eq(1)
        client.revoked_at.should be_nil

        tok_hash, state_hash = Random::Secure.hex(32), Random::Secure.hex(32)
        ControlModelSpec::R::AuthlyToken.insert(c).values(key_hash: tok_hash, payload: %({"sub":"account:1"}), expires_at: expires).commit
        auth_tok = ControlModelSpec::R::AuthlyToken.on(c).where(key_hash: tok_hash).first!
        auth_tok.id!.should eq(tok_hash)
        auth_tok.revoked.should be_false
        auth_tok.payload["sub"].as_s.should eq("account:1")

        ControlModelSpec::R::AuthlyState.insert(c).values(key_hash: state_hash, payload: %({"purpose":"mfa"}), expires_at: expires).commit
        auth_state = ControlModelSpec::R::AuthlyState.on(c).where(key_hash: state_hash).first!
        auth_state.attempts.should eq(0)
        auth_state.payload["purpose"].as_s.should eq("mfa")

        ControlModelSpec::R::AuthlyExternalIdentity.insert(c).values(id: ext_id.to_s, account_id: account, issuer: "https://idp.example", subject: "sub-1").commit
        ext = ControlModelSpec::R::AuthlyExternalIdentity.on(c).where(id: ext_id.to_s).first!
        ext.account_id.should eq(account)

        ControlModelSpec::R::AuthlyFactor.insert(c).values(account_id: account, secret: "sealed-totp").commit
        factor = ControlModelSpec::R::AuthlyFactor.on(c).where(account_id: account).first!
        factor.enabled.should be_false
        factor.last_step.should be_nil

        rec_hash = Random::Secure.hex(32)
        ControlModelSpec::R::AuthlyRecoveryCode.insert(c).values(code_hash: rec_hash, account_id: account).commit
        rec = ControlModelSpec::R::AuthlyRecoveryCode.on(c).where(code_hash: rec_hash).first!
        rec.account_id.should eq(account)

        tx.rollback
      end
    end

    it "keeps CQL reads and writes on the caller's transaction and rolls them back" do
      event = "rollback-#{UUID.random}"
      db.transaction do |tx|
        ControlModelSpec::R::BillingEvent.insert(tx).values(event_id: event).commit
        ControlModelSpec::R::BillingEvent.on(tx).where(event_id: event).first.should_not be_nil
        ControlModelSpec::R::BillingEvent.on(db).where(event_id: event).first.should be_nil
        tx.rollback
      end
      ControlModelSpec::R::BillingEvent.on(db).where(event_id: event).first.should be_nil
      db.query_one("SELECT 1", as: Int32).should eq(1)
    end

    it "updates and deletes a membership using both keys without touching another tenant" do
      db.transaction do |tx|
        c = tx.connection
        org, _, account = ControlModelSpec.seed(c)
        other = UUID.random
        ControlModelSpec::R::Organization.insert(c).values(id: other.to_s, slug: "cql-#{other}", name: "Other").commit
        ControlModelSpec::R::OrganizationMembership.insert(c).values(organization_id: other.to_s, account_id: account, role: "viewer").commit
        ControlModelSpec::R::OrganizationMembership.update(c).set(role: "operator").where(organization_id: org.to_s, account_id: account).commit.rows_affected.should eq(1)
        ControlModelSpec::R::OrganizationMembership.on(c).where(organization_id: org.to_s, account_id: account).first!.role.should eq("operator")
        ControlModelSpec::R::OrganizationMembership.on(c).where(organization_id: other.to_s, account_id: account).first!.role.should eq("viewer")
        ControlModelSpec::R::OrganizationMembership.delete(c).where(organization_id: org.to_s, account_id: account).commit.rows_affected.should eq(1)
        ControlModelSpec::R::OrganizationMembership.on(c).where(account_id: account).all.size.should eq(1)
        tx.rollback
      end
    end
  end
end
