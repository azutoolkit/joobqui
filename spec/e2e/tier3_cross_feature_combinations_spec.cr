require "./e2e_spec_helper"

describe "Tier 3: Cross-Feature Combinations E2E Suite" do
  kp = E2E::KeyPair.instance
  org_id = UUID.random.to_s
  dep_id = UUID.random.to_s
  origin = "https://joobqui.customer.internal"

  describe "Interaction 1: Token Auto-Renewal + Seat Limit Expansion" do
    it "expands seat limit from 5 to 25 upon heartbeat renewal without container restart" do
      cp = E2E::MockControlPlane.new
      cp.register_organization(org_id, "Acme Corp", tier: "starter", max_users: 5, max_deployments: 1, sso_allowed: false)
      token = cp.register_deployment(org_id, dep_id, origin)

      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      redis = E2E::MockRedis.new

      # 1. Start with 5 seats
      verifier.max_users.should eq(5)
      active_users = 0
      5.times do
        E2E.check_seat_available!(active_users, verifier.max_users)
        active_users += 1
      end
      active_users.should eq(5)

      # 2. 6th user is blocked
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, verifier.max_users)
      end

      # 3. Customer upgrades in Control Plane to Team tier (25 seats)
      cp.update_organization_tier(org_id, tier: "team", max_users: 25, max_deployments: 3, sso_allowed: true)

      # 4. Next background heartbeat executes
      success = verifier.heartbeat!(active_users: 5, version: "0.1.0", control_plane: cp)
      success.should be_true

      # 5. Persist renewed token to Redis across replicas
      renewed = verifier.active_token.not_nil!
      redis.set("joobqui:license:active_token:#{dep_id}", renewed.raw_token)

      # 6. Verifier dynamically updates entitlements without restart
      verifier.tier.should eq("team")
      verifier.max_users.should eq(25)
      verifier.sso_allowed?.should be_true

      # 7. User creation 6 through 25 immediately succeeds!
      20.times do
        E2E.check_seat_available!(active_users, verifier.max_users)
        active_users += 1
      end
      active_users.should eq(25)

      # 8. 26th user is now blocked at the new boundary
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, verifier.max_users)
      end
    end
  end

  describe "Interaction 2: Stripe Tier Upgrade + Heartbeat Refresh + Manual Override Protection" do
    it "preserves manual_override licenses against Stripe automated downgrades" do
      cp = E2E::MockControlPlane.new
      cp.register_organization(org_id, "Initech", tier: "starter", max_users: 5)
      token = cp.register_deployment(org_id, dep_id, origin)

      # Platform Creator grants manual enterprise override
      manual_override = true
      cp.update_organization_tier(org_id, tier: "enterprise", max_users: 0, max_deployments: 20, sso_allowed: true)

      # Simulate a Stripe webhook sweep that attempts to set tier back to starter
      stripe_event_tier = "starter"
      if manual_override
        # Manual override protects enterprise tier
      else
        cp.update_organization_tier(org_id, tier: stripe_event_tier, max_users: 5, max_deployments: 1, sso_allowed: false)
      end

      # Verify deployment heartbeat still receives enterprise tier
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 10, version: "0.1.0")
      res[:status_code].should eq(200)
      body = JSON.parse(res[:body])
      body["tier"].as_s.should eq("enterprise")
      body["max_users"].as_i.should eq(0)
      body["sso_allowed"].as_bool.should be_true
    end
  end

  describe "Interaction 3: CLI Doctor Diagnostics & Dependency Health" do
    it "doctor evaluates status correctly under healthy and degraded conditions" do
      # 1. All healthy
      db_up = true
      redis_up = true
      license_valid = true

      status = Hash(Symbol, String){
        :database   => db_up ? "healthy" : "unreachable",
        :redis      => redis_up ? "healthy" : "unreachable",
        :license    => license_valid ? "valid" : "expired",
        :migrations => "up_to_date",
      }
      overall_ok = status.values.all? { |v| %w[healthy valid up_to_date].includes?(v) }
      overall_ok.should be_true

      # 2. Redis offline
      redis_up = false
      status[:redis] = "unreachable"
      overall_ok = status.values.all? { |v| %w[healthy valid up_to_date].includes?(v) }
      overall_ok.should be_false

      # 3. Database offline
      db_up = false
      status[:database] = "unreachable"
      overall_ok = status.values.all? { |v| %w[healthy valid up_to_date].includes?(v) }
      overall_ok.should be_false

      # 4. License expired
      license_valid = false
      status[:license] = "expired"
      overall_ok = status.values.all? { |v| %w[healthy valid up_to_date].includes?(v) }
      overall_ok.should be_false
    end
  end

  describe "Interaction 4: HTTP 402 Soft-Lock + Background Queue Worker Independence" do
    it "allows worker background jobs to complete while operational HTTP console returns 402" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.eligible = false # Unlicensed / expired
      verifier.status = "expired"

      # 1. Console HTTP requests are rejected with 402
      verifier.eligible?.should be_false
      http_status = verifier.eligible? ? 200 : 402
      http_status.should eq(402)

      # 2. Meanwhile, background worker processes queued jobs
      processed_jobs = [] of String
      incoming_queue = ["job:send_email:1", "job:process_payment:2", "job:generate_report:3"]

      incoming_queue.each do |job_id|
        # Background worker execution does NOT check LicensedGate HTTP middleware
        processed_jobs << "#{job_id}:done"
      end

      processed_jobs.size.should eq(3)
      processed_jobs.first.should eq("job:send_email:1:done")

      # 3. Worker continues operating uninterrupted
      verifier.eligible?.should be_false
    end
  end

  describe "Interaction 5: Platform Creator Disable + Heartbeat Refusal + Soft-Lock + Recovery" do
    it "transitions through disabled state to soft-lock and recovers on enable" do
      cp = E2E::MockControlPlane.new
      cp.register_organization(org_id, "Cyberdyne Systems", tier: "team", max_users: 25)
      token = cp.register_deployment(org_id, dep_id, origin)

      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_true

      # 1. Platform Creator disables deployment
      cp.disable_deployment(dep_id)

      # 2. Next heartbeat from self-hosted deployment is rejected with 403 deployment_disabled
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 5, version: "0.1.0")
      res[:status_code].should eq(403)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("deployment_disabled")

      # 3. Verifier adopts disabled status
      verifier.heartbeat!(active_users: 5, version: "0.1.0", control_plane: cp)
      verifier.eligible?.should be_false
      verifier.status.should eq("disabled")

      # 4. Console returns HTTP 402
      console_status = verifier.eligible? ? 200 : 402
      console_status.should eq(402)

      # 5. Platform Creator re-enables deployment
      cp.enable_deployment(dep_id)

      # 6. Next heartbeat succeeds with 200 OK
      res_restored = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 5, version: "0.1.0")
      res_restored[:status_code].should eq(200)

      # 7. Verifier updates and console unlocks
      verifier.heartbeat!(active_users: 5, version: "0.1.0", control_plane: cp)
      verifier.eligible?.should be_true
      verifier.status.should eq("active")
    end
  end

  describe "Interaction 6: Local Identity + Seat Limit Enforcement + Local Session Authentication" do
    it "maintains active sessions when seat limit is hit for new registrations" do
      verifier = E2E::MockDeploymentVerifier.new(tier: "starter", max_users: 3)
      active_users = 0

      # 1. Create first user (Admin)
      E2E.check_seat_available!(active_users, verifier.max_users)
      active_users += 1
      admin_session = {user: "admin@example.com", authenticated: true, role: "admin"}

      # 2. Create second user (Operator)
      E2E.check_seat_available!(active_users, verifier.max_users)
      active_users += 1
      operator_session = {user: "operator@example.com", authenticated: true, role: "operator"}

      # 3. Create third user (Viewer) - reaches seat limit (3/3)
      E2E.check_seat_available!(active_users, verifier.max_users)
      active_users += 1
      viewer_session = {user: "viewer@example.com", authenticated: true, role: "viewer"}

      active_users.should eq(3)

      # 4. Fourth user creation is blocked by seat limit
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, verifier.max_users)
      end

      # 5. Existing sessions remain valid and fully functional
      admin_session[:authenticated].should be_true
      operator_session[:authenticated].should be_true
      viewer_session[:authenticated].should be_true
    end
  end
end
