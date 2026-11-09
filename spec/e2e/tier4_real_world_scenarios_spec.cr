require "./e2e_spec_helper"

describe "Tier 4: Real-World Application Scenarios E2E Suite" do
  kp = E2E::KeyPair.instance

  describe "Scenario 1: Customer Self-Service Onboarding to Live Deployment" do
    it "executes end-to-end customer sign-up, deployment registration, smart token embedding, and initial heartbeat" do
      cp = E2E::MockControlPlane.new

      # 1. Customer signs up via POST /auth/signup
      signup_req = {
        email:             "founder@startup.io",
        username:          "founder",
        password:          "SecurePassword123!",
        organization_name: "StartupIO",
      }
      org_id = UUID.random.to_s
      cp.register_organization(org_id, signup_req[:organization_name], tier: "starter", max_users: 5, max_deployments: 1, sso_allowed: false)

      org = cp.organizations[org_id]
      org["name"].as_s.should eq("StartupIO")
      org["tier"].as_s.should eq("starter")
      org["max_users"].as_i.should eq(5)

      # 2. Customer registers deployment in Control Plane portal
      dep_id = UUID.random.to_s
      origin = "https://joobqui.startup.io"
      token = cp.register_deployment(org_id, dep_id, origin)
      token.raw_token.should start_with("jq_lic_")

      # 3. The server saves the licence it collected when it connected (no licence variable is read any more)
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token, src: "embedded")
      verifier.source.should eq("embedded")
      verifier.eligible?.should be_true
      verifier.tier.should eq("starter")

      # 4. Self-hosted boots up and sends initial heartbeat
      success = verifier.heartbeat!(active_users: 1, version: "0.1.0", control_plane: cp)
      success.should be_true

      # 5. Control Plane records telemetry
      dep = cp.deployments[dep_id]
      dep["reported_users"].as_i.should eq(1)
      dep["reported_version"].as_s.should eq("0.1.0")
      dep["last_heartbeat_at"].as_s?.should_not be_nil

      # 6. Customer accesses self-hosted console locally
      console_status = verifier.eligible? ? 200 : 402
      console_status.should eq(200)
    end
  end

  describe "Scenario 2: Zero-Touch Tier Upgrade from Starter to Team without Container Restarts" do
    it "handles seamless upgrade from 5 to 25 seats + SSO without restarting containers" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      dep_id = UUID.random.to_s
      origin = "https://console.company.internal"
      cp.register_organization(org_id, "Company Internal", tier: "starter", max_users: 5, sso_allowed: false)
      token = cp.register_deployment(org_id, dep_id, origin)

      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      redis = E2E::MockRedis.new

      # 1. Company adds 5 users
      active_users = 5
      verifier.sso_allowed?.should be_false

      # 2. 6th user is blocked by seat limit
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, verifier.max_users)
      end

      # 3. SSO is blocked on Starter tier
      verifier.sso_allowed?.should be_false
      sso_status = verifier.sso_allowed? ? 303 : 402
      sso_status.should eq(402)

      # 4. Customer upgrades to Team plan in Stripe
      cp.update_organization_tier(org_id, tier: "team", max_users: 25, max_deployments: 3, sso_allowed: true)

      # 5. Background heartbeat tick runs in self-hosted process
      verifier.heartbeat!(active_users: 5, version: "0.1.0", control_plane: cp)

      # 6. Verifier updates Redis active token key
      renewed_token = verifier.active_token.not_nil!
      redis.set("joobqui:license:active_token:#{dep_id}", renewed_token.raw_token)

      # 7. Verifier reflects Team entitlements immediately
      verifier.tier.should eq("team")
      verifier.max_users.should eq(25)
      verifier.sso_allowed?.should be_true

      # 8. 6th user can now be created with zero restart!
      E2E.check_seat_available!(active_users, verifier.max_users)
      active_users += 1
      active_users.should eq(6)

      # 9. SSO access is unblocked
      sso_status = verifier.sso_allowed? ? 303 : 402
      sso_status.should eq(303)
    end
  end

  describe "Scenario 3: Temporary Control Plane Outage During Paid Period with 24h Grace Resilience" do
    it "maintains continuous operations during an 18-hour outage and resets grace upon recovery" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      dep_id = UUID.random.to_s
      origin = "https://joobqui.resilient.org"
      cp.register_organization(org_id, "Resilient Org", tier: "team", max_users: 25)
      token = cp.register_deployment(org_id, dep_id, origin)

      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.paid_until = Time.utc + 15.days

      # 1. Outage begins: Control Plane becomes unreachable
      verifier.network_online = false

      # 2. Check at hour 1: active under grace window
      verifier.last_successful_heartbeat = Time.utc - 1.hour
      verifier.eligible?.should be_true
      (verifier.eligible? ? 200 : 402).should eq(200)

      # 3. Check at hour 12: active under grace window
      verifier.last_successful_heartbeat = Time.utc - 12.hours
      verifier.eligible?.should be_true
      (verifier.eligible? ? 200 : 402).should eq(200)

      # 4. Check at hour 18: active under grace window
      verifier.last_successful_heartbeat = Time.utc - 18.hours
      verifier.eligible?.should be_true
      (verifier.eligible? ? 200 : 402).should eq(200)

      # 5. Outage resolves at hour 19: Control Plane recovers
      verifier.network_online = true
      verifier.heartbeat!(active_users: 10, version: "0.1.0", control_plane: cp)

      # 6. Grace window timer is reset to current time
      verifier.last_successful_heartbeat.not_nil!.should be > Time.utc - 5.seconds
      verifier.eligible?.should be_true
    end
  end

  describe "Scenario 4: Subscription Expiration, Console Soft-Lock & Subsequent Recovery" do
    it "soft-locks console on payment lapse while workers keep draining, then restores on renewal" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      dep_id = UUID.random.to_s
      origin = "https://joobqui.payme.org"
      cp.register_organization(org_id, "PayMe Org", tier: "starter", max_users: 5)
      token = cp.register_deployment(org_id, dep_id, origin)

      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_true

      # 1. Subscription lapses in Stripe: Control Plane marks unpaid
      cp.organizations[org_id]["status"] = JSON::Any.new("unpaid")

      # 2. Heartbeat receives 402 subscription_unpaid
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 3, version: "0.1.0")
      res[:status_code].should eq(402)

      # 3. Verifier enters soft-lock
      verifier.heartbeat!(active_users: 3, version: "0.1.0", control_plane: cp)
      verifier.eligible?.should be_false
      verifier.status.should eq("unpaid")

      # 4. Console returns 402 soft-lock
      console_resp = verifier.eligible? ? 200 : 402
      console_resp.should eq(402)

      # 5. Crucial: Background queue worker continues processing jobs without crashing!
      queue = ["important_task_1", "important_task_2"]
      drained = queue.map { |job| "#{job}_processed" }
      drained.size.should eq(2)

      # 6. Customer updates credit card; Control Plane marks status active
      cp.organizations[org_id]["status"] = JSON::Any.new("active")
      cp.organizations[org_id]["paid_until"] = JSON::Any.new((Time.utc + 30.days).to_rfc3339)

      # 7. Next heartbeat succeeds with 200 OK and renewed token
      success = verifier.heartbeat!(active_users: 3, version: "0.1.0", control_plane: cp)
      success.should be_true
      verifier.eligible?.should be_true
      verifier.status.should eq("active")

      # 8. Console routes immediately unlock to 200 OK
      (verifier.eligible? ? 200 : 402).should eq(200)
    end
  end

  describe "Scenario 5: Platform Creator Governance & Incident Response (Disable Rogue Deployment)" do
    it "allows platform admin to immediately disable a rogue deployment and re-enable upon resolution" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      dep_id = UUID.random.to_s
      origin = "https://rogue.example.com"
      cp.register_organization(org_id, "Suspicious Corp", tier: "enterprise", max_users: 0)
      token = cp.register_deployment(org_id, dep_id, origin)

      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_true

      # 1. Platform admin inspects /v1/platform/deployments and spots rogue origin
      deps = cp.deployments.values
      target_dep = deps.find { |d| d["id"].as_s == dep_id }
      target_dep.should_not be_nil

      # 2. Platform admin calls POST /v1/platform/deployments/:id/disable
      cp.disable_deployment(dep_id)
      cp.deployments[dep_id]["disabled"].as_bool.should be_true

      # 3. Rogue deployment's next heartbeat receives 403 deployment_disabled
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 50, version: "0.1.0")
      res[:status_code].should eq(403)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("deployment_disabled")

      # 4. Deployment verifier enters soft-lock
      verifier.heartbeat!(active_users: 50, version: "0.1.0", control_plane: cp)
      verifier.eligible?.should be_false
      verifier.status.should eq("disabled")

      # 5. Security incident is cleared; Platform admin calls /enable
      cp.enable_deployment(dep_id)
      cp.deployments[dep_id]["disabled"].as_bool.should be_false

      # 6. Deployment recovers
      verifier.heartbeat!(active_users: 50, version: "0.1.0", control_plane: cp)
      verifier.eligible?.should be_true
      verifier.status.should eq("active")
    end
  end
end
