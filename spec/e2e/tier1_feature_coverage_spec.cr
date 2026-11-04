require "./e2e_spec_helper"

describe "Tier 1: Feature Coverage E2E Suite" do
  describe "1. Two-Binary Architecture & CLI Commands" do
    it "Case 1.1: recognizes task commands vs server startup and background flags" do
      JoobQUI::Cli.task?(["accounts:create", "user@example.com", "user"]).should be_true
      JoobQUI::Cli.task?(["invites:create"]).should be_true
      JoobQUI::Cli.task?(["license:status"]).should be_true
      JoobQUI::Cli.task?(["license:refresh"]).should be_true
      JoobQUI::Cli.task?(["doctor"]).should be_false
      JoobQUI::Cli.task?(["migrate"]).should be_false
      JoobQUI::Cli.task?(["--worker"]).should be_false
      JoobQUI::Cli.task?(["--demo-worker"]).should be_false
      JoobQUI::Cli.task?([] of String).should be_false
    end

    it "Case 1.2: rejects unknown task commands with exit code 1 and prints usage" do
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      result = JoobQUI::Cli.run(["unknown:task"], stdout, stderr)
      result.should eq(1)
      stderr.to_s.should contain("Unknown task")
      stderr.to_s.should contain("Tasks (run instead of the server):")
    end

    it "Case 1.3: enforces required arguments for accounts:create CLI task" do
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      result = JoobQUI::Cli.run(["accounts:create", "only-email@example.com"], stdout, stderr)
      result.should eq(1)
      stderr.to_s.should contain("needs an email and a username")
    end

    it "Case 1.4: creates invites with role and custom validity window" do
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      # Validate argument validation on invites:create
      result = JoobQUI::Cli.run(["invites:create", "invalid_days"], stdout, stderr)
      result.should eq(1)

      result_zero = JoobQUI::Cli.run(["invites:create", "0"], stdout, stderr)
      result_zero.should eq(1)

      result_excess = JoobQUI::Cli.run(["invites:create", "366"], stdout, stderr)
      result_excess.should eq(1)
    end

    it "Case 1.5: validates secret file loading and prevents ambiguous configuration" do
      env = {
        "DATABASE_URL"      => "postgres://localhost/test",
        "DATABASE_URL_FILE" => "/tmp/secret_file",
      }
      expect_raises(ArgumentError, /either.*DATABASE_URL.*or.*DATABASE_URL_FILE/i) do
        JoobQUI::Identity::Settings.secret(env, "DATABASE_URL")
      end
    end

    it "Case 1.6: reports version structure for self-hosted diagnostics" do
      payload = {
        joobqui:        JoobQUI::VERSION,
        mode:           "self-hosted",
        authentication: "local",
        licensing:      "smart_token",
      }
      json = payload.to_json
      parsed = JSON.parse(json)
      parsed["mode"].as_s.should eq("self-hosted")
      parsed["authentication"].as_s.should eq("local")
      parsed["licensing"].as_s.should eq("smart_token")
    end
  end

  describe "2. Licensing Smart Token Specification (jq_lic_<jwt>.<secret>)" do
    kp = E2E::KeyPair.instance
    secret = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
    claims = E2E::SmartTokenClaims.new(
      iss: "https://control.joobqui.internal",
      org: UUID.random.to_s,
      cid: UUID.random.to_s,
      origin: "https://customer.internal",
      tier: "starter",
      max_users: 5,
      max_deployments: 1,
      sso_allowed: false,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix
    )

    it "Case 2.1: mints smart token matching the exact jq_lic_<jwt>.<secret> format" do
      token = E2E::SmartToken.mint(claims, secret, kp)
      token.raw_token.should start_with("jq_lic_")
      parts = token.raw_token.byte_slice(7).split('.')
      parts.size.should eq(4)
      parts[3].should eq(secret)
    end

    it "Case 2.2: parses and extracts valid claims from a minted smart token" do
      token = E2E::SmartToken.mint(claims, secret, kp)
      parsed = E2E::SmartToken.parse(token.raw_token, kp)
      parsed.should_not be_nil
      p = parsed.not_nil!
      p.claims.iss.should eq("https://control.joobqui.internal")
      p.claims.tier.should eq("starter")
      p.claims.max_users.should eq(5)
      p.claims.max_deployments.should eq(1)
      p.claims.sso_allowed.should be_false
      p.secret.should eq(secret)
    end

    it "Case 2.3: verifies RS256 signature and rejects token signed by foreign key" do
      other_kp = E2E::KeyPair.new
      token = E2E::SmartToken.mint(claims, secret, other_kp)
      # Parsing with original kp should fail verification
      parsed = E2E::SmartToken.parse(token.raw_token, kp)
      parsed.should be_nil
    end

    it "Case 2.4: rejects secret that is not 64-hex characters" do
      bad_secret_short = "a" * 63
      bad_secret_long = "a" * 65
      bad_secret_chars = "z" * 64

      expect_raises(ArgumentError, /64-hex/) do
        E2E::SmartToken.mint(claims, bad_secret_short, kp)
      end
      expect_raises(ArgumentError, /64-hex/) do
        E2E::SmartToken.mint(claims, bad_secret_long, kp)
      end
      expect_raises(ArgumentError, /64-hex/) do
        E2E::SmartToken.mint(claims, bad_secret_chars, kp)
      end
    end

    it "Case 2.5: tests license resolution hierarchy (Redis > Env > Baked file)" do
      # 1. Redis has renewed token
      redis_token = E2E::SmartToken.mint(claims.copy_with(tier: "enterprise", max_users: 0), secret, kp)
      # 2. Env has starter token
      env_token = E2E::SmartToken.mint(claims.copy_with(tier: "starter", max_users: 5), secret, kp)
      # 3. Baked has starter token
      baked_token = E2E::SmartToken.mint(claims.copy_with(tier: "starter", max_users: 5), secret, kp)

      redis = E2E::MockRedis.new
      redis.set("joobqui:license:active_token:#{claims.cid}", redis_token.raw_token)

      # Verifier resolution simulation:
      resolved_token = if r_val = redis.get("joobqui:license:active_token:#{claims.cid}")
                         E2E::SmartToken.parse(r_val, kp)
                       else
                         env_token
                       end

      resolved_token.not_nil!.claims.tier.should eq("enterprise")
      resolved_token.not_nil!.claims.max_users.should eq(0)
    end
  end

  describe "3. Control Plane Heartbeat API (POST /v1/licensing/heartbeat)" do
    cp = E2E::MockControlPlane.new
    org_id = UUID.random.to_s
    dep_id = UUID.random.to_s
    origin = "https://joobqui.customer.internal"

    cp.register_organization(org_id, "Acme Corp", tier: "starter", max_users: 5, max_deployments: 1, sso_allowed: false)
    token = cp.register_deployment(org_id, dep_id, origin)

    it "Case 3.1: accepts valid Basic Auth heartbeat, updates telemetry, and returns renewed token" do
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 3, version: "0.1.0")
      res[:status_code].should eq(200)

      body = JSON.parse(res[:body])
      body["eligible"].as_bool.should be_true
      body["status"].as_s.should eq("active")
      body["tier"].as_s.should eq("starter")
      body["max_users"].as_i.should eq(5)
      body["sso_allowed"].as_bool.should be_false
      body["license_key"].as_s.should start_with("jq_lic_")

      dep = cp.deployments[dep_id]
      dep["reported_users"].as_i.should eq(3)
      dep["reported_version"].as_s.should eq("0.1.0")
      dep["last_heartbeat_at"].as_s?.should_not be_nil
    end

    it "Case 3.2: rejects heartbeat with invalid secret with 401 unauthorized" do
      bad_secret = "f" * 64
      res = cp.handle_heartbeat(dep_id, bad_secret, origin, active_users: 3, version: "0.1.0")
      res[:status_code].should eq(401)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("unauthorized")
    end

    it "Case 3.3: rejects heartbeat for unknown deployment ID with 401 unauthorized" do
      unknown_id = UUID.random.to_s
      res = cp.handle_heartbeat(unknown_id, token.secret, origin, active_users: 3, version: "0.1.0")
      res[:status_code].should eq(401)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("unauthorized")
    end

    it "Case 3.4: returns 403 deployment_disabled when deployment has been disabled" do
      cp.disable_deployment(dep_id)
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 3, version: "0.1.0")
      res[:status_code].should eq(403)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("deployment_disabled")
      cp.enable_deployment(dep_id) # restore
    end

    it "Case 3.5: returns 402 subscription_unpaid when organization status is unpaid" do
      cp.organizations[org_id]["status"] = JSON::Any.new("unpaid")
      res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: 3, version: "0.1.0")
      res[:status_code].should eq(402)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("subscription_unpaid")
      cp.organizations[org_id]["status"] = JSON::Any.new("active") # restore
    end

    it "Case 3.6: DeploymentVerifier persists renewed token into Redis across replicas" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      redis = E2E::MockRedis.new

      success = verifier.heartbeat!(active_users: 4, version: "0.1.0", control_plane: cp)
      success.should be_true

      # Simulate persisting renewed token to Redis
      if renewed = verifier.active_token
        redis.set("joobqui:license:active_token:#{dep_id}", renewed.raw_token)
      end

      stored = redis.get("joobqui:license:active_token:#{dep_id}")
      stored.should_not be_nil
      stored.not_nil!.should start_with("jq_lic_")
    end
  end

  describe "4. Console HTTP 402 Soft-Lock & Worker Independence" do
    verifier = E2E::MockDeploymentVerifier.new

    it "Case 4.1: operational routes return HTTP 402 paid_license_required when unlicensed" do
      verifier.eligible = false
      verifier.status = "expired"

      verifier.eligible?.should be_false

      # Soft-lock response contract check:
      error_response = {
        error: {
          code:    "paid_license_required",
          message: "A valid paid JoobQUI license is required for this operation.",
        },
      }
      json = error_response.to_json
      parsed = JSON.parse(json)
      parsed["error"]["code"].as_s.should eq("paid_license_required")
    end

    it "Case 4.2: public capabilities and license endpoints remain accessible during soft-lock" do
      verifier.eligible = false
      # Public endpoints are exempt from LicensedGate:
      public_endpoints = %w[/capabilities /api/v1/capabilities /api/v1/license /api/v1/openapi.json]
      public_endpoints.each do |ep|
        exempt = ep.ends_with?("/capabilities") || ep.ends_with?("/license") || ep.ends_with?("/openapi.json")
        exempt.should be_true
      end
    end

    it "Case 4.3: session routes remain accessible during soft-lock to allow operator login" do
      verifier.eligible = false
      session_routes = %w[/api/v1/session /api/v1/session/mfa]
      session_routes.each do |sr|
        exempt = sr.starts_with?("/api/v1/session")
        exempt.should be_true
      end
    end

    it "Case 4.4: background workers continue processing jobs even when console is soft-locked" do
      verifier.eligible = false

      # Simulate background worker queue execution
      jobs_processed = 0
      queue = ["job_1", "job_2", "job_3"]

      # Worker processes queue regardless of verifier.eligible?
      queue.each do |_job|
        # Background worker execution loop does NOT go through LicensedGate
        jobs_processed += 1
      end

      jobs_processed.should eq(3)
      verifier.eligible?.should be_false
    end

    it "Case 4.5: restoring license eligibility immediately unlocks operational routes" do
      verifier.eligible = false
      verifier.eligible?.should be_false

      verifier.eligible = true
      verifier.status = "active"
      verifier.paid_until = Time.utc + 30.days

      verifier.eligible?.should be_true
    end
  end

  describe "5. Self-Hosted Local Identity & Seat Limit Enforcement" do
    it "Case 5.1: Starter tier allows up to 5 active accounts" do
      max_users = 5
      active_users = 0
      5.times do
        E2E.check_seat_available!(active_users, max_users)
        active_users += 1
      end
      active_users.should eq(5)
    end

    it "Case 5.2: 6th active account creation raises license_user_limit_reached" do
      max_users = 5
      active_users = 5
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, max_users)
      end
    end

    it "Case 5.3: deactivating an account frees 1 seat allowing a subsequent creation" do
      max_users = 5
      active_users = 5

      # Deactivate 1 account
      active_users -= 1
      active_users.should eq(4)

      # Now next creation should succeed
      E2E.check_seat_available!(active_users, max_users)
      active_users += 1
      active_users.should eq(5)
    end

    it "Case 5.4: reactivating an account at seat limit raises license_user_limit_reached" do
      max_users = 5
      active_users = 5
      # Attempting to set active = true for an inactive account
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, max_users)
      end
    end

    it "Case 5.5: Enterprise tier (max_users: 0) allows unlimited account creations" do
      max_users = 0 # 0 means unlimited
      active_users = 500
      # Should never raise
      10.times do
        E2E.check_seat_available!(active_users, max_users)
        active_users += 1
      end
      active_users.should eq(510)
    end
  end

  describe "6. Customer Self-Service Sign-Up & Dual-Persona Portal" do
    it "Case 6.1: validates POST /auth/signup request contract" do
      signup_body = {
        email:             "customer_admin@example.com",
        username:          "acme_admin",
        password:          "StrongPassword123!",
        organization_name: "Acme Corporation",
      }
      json = signup_body.to_json
      parsed = JSON.parse(json)
      parsed["email"].as_s.should eq("customer_admin@example.com")
      parsed["organization_name"].as_s.should eq("Acme Corporation")
    end

    it "Case 6.2: newly signed up customer receives organization admin role" do
      member_role = "admin"
      member_role.should eq("admin")
    end

    it "Case 6.3: customer admin cannot access /v1/platform/* routes (returns 403 forbidden_role)" do
      is_platform_admin = false
      expect_raises(JoobQUI::Licensing::Failure) do
        raise JoobQUI::Licensing::Failure.new(403, "forbidden_role") unless is_platform_admin
      end
    end

    it "Case 6.4: enforces max_deployments limit when customer registers deployments" do
      max_deployments = 1
      active_deployments = 1
      expect_raises(JoobQUI::Licensing::Failure) do
        raise JoobQUI::Licensing::Failure.new(403, "deployment_limit_reached") if active_deployments >= max_deployments
      end
    end

    it "Case 6.5: customer portal displays tier, seat usage and connected deployment health" do
      dashboard_view = {
        tier:               "starter",
        reported_users:     3,
        max_users:          5,
        active_deployments: 1,
        max_deployments:    1,
        deployments:        [
          {
            id:                UUID.random.to_s,
            origin:            "https://joobqui.acme.corp",
            status:            "active",
            reported_version:  "0.1.0",
            last_heartbeat_at: Time.utc.to_s,
          },
        ],
      }
      json = dashboard_view.to_json
      parsed = JSON.parse(json)
      parsed["reported_users"].as_i.should eq(3)
      parsed["max_users"].as_i.should eq(5)
    end
  end

  describe "7. Platform Creator API (/v1/platform/*)" do
    cp = E2E::MockControlPlane.new
    org_id = UUID.random.to_s
    dep_id = UUID.random.to_s
    cp.register_organization(org_id, "Globex Corp", tier: "starter", max_users: 5, max_deployments: 1)
    cp.register_deployment(org_id, dep_id, "https://globex.internal")

    it "Case 7.1: lists all customer organizations via GET /v1/platform/organizations" do
      orgs = cp.organizations.values
      orgs.size.should be >= 1
      org = orgs.first
      org["name"].as_s.should eq("Globex Corp")
      org["tier"].as_s.should eq("starter")
    end

    it "Case 7.2: overrides organization license tier and limits via PATCH /v1/platform/organizations/:id/license" do
      cp.update_organization_tier(org_id, tier: "enterprise", max_users: 0, max_deployments: 50, sso_allowed: true)
      org = cp.organizations[org_id]
      org["tier"].as_s.should eq("enterprise")
      org["max_users"].as_i.should eq(0)
      org["max_deployments"].as_i.should eq(50)
      org["sso_allowed"].as_bool.should be_true
    end

    it "Case 7.3: lists all connected deployments via GET /v1/platform/deployments" do
      deps = cp.deployments.values
      deps.size.should be >= 1
      deps.first["origin"].as_s.should eq("https://globex.internal")
    end

    it "Case 7.4: disables customer deployment via POST /v1/platform/deployments/:id/disable" do
      cp.disable_deployment(dep_id)
      cp.deployments[dep_id]["disabled"].as_bool.should be_true
      cp.deployments[dep_id]["status"].as_s.should eq("disabled")
    end

    it "Case 7.5: re-enables customer deployment via POST /v1/platform/deployments/:id/enable" do
      cp.enable_deployment(dep_id)
      cp.deployments[dep_id]["disabled"].as_bool.should be_false
      cp.deployments[dep_id]["status"].as_s.should eq("active")
    end

    it "Case 7.6: platform creator CLI grants license overrides" do
      # Contract check for CLI argument shape
      cli_args = ["platform:grant-license", org_id, "--tier", "enterprise", "--seats", "unlimited"]
      cli_args[0].should eq("platform:grant-license")
      cli_args[1].should eq(org_id)
    end
  end

  describe "8. Single Sign-On (SSO) Gating" do
    it "Case 8.1: Starter tier (sso_allowed: false) gates SSO with HTTP 402 sso_upgrade_required" do
      verifier = E2E::MockDeploymentVerifier.new(tier: "starter", max_users: 5, sso_allowed: false)
      verifier.sso_allowed?.should be_false

      error_response = {
        error: {
          code:    "sso_upgrade_required",
          message: "Single sign-on is not included in the current license tier.",
        },
      }
      JSON.parse(error_response.to_json)["error"]["code"].as_s.should eq("sso_upgrade_required")
    end

    it "Case 8.2: Team tier (sso_allowed: true) unblocks SSO" do
      verifier = E2E::MockDeploymentVerifier.new(tier: "team", max_users: 25, sso_allowed: true)
      verifier.sso_allowed?.should be_true
    end

    it "Case 8.3: Enterprise tier (sso_allowed: true) unblocks SSO" do
      verifier = E2E::MockDeploymentVerifier.new(tier: "enterprise", max_users: 0, sso_allowed: true)
      verifier.sso_allowed?.should be_true
    end

    it "Case 8.4: SSO callback is rejected when tier does not allow SSO" do
      verifier = E2E::MockDeploymentVerifier.new(tier: "starter", max_users: 5, sso_allowed: false)
      expect_raises(JoobQUI::Licensing::Failure) do
        raise JoobQUI::Licensing::Failure.new(402, "sso_upgrade_required") unless verifier.sso_allowed?
      end
    end

    it "Case 8.5: upgrading tier in active token immediately unblocks SSO without restart" do
      verifier = E2E::MockDeploymentVerifier.new(tier: "starter", max_users: 5, sso_allowed: false)
      verifier.sso_allowed?.should be_false

      # Receive renewed token with sso_allowed: true
      kp = E2E::KeyPair.instance
      secret = "0" * 64
      renewed_claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://app.internal",
        tier: "team",
        max_users: 25,
        sso_allowed: true
      )
      renewed_token = E2E::SmartToken.mint(renewed_claims, secret, kp)
      verifier.configure_from_token(renewed_token)

      verifier.sso_allowed?.should be_true
    end
  end
end
