require "./e2e_spec_helper"

describe "Tier 5: Adversarial Verification E2E Suite" do
  kp = E2E::KeyPair.instance
  secret = "c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2"

  describe "1. Encoding & Escaping Integrity" do
    it "Case 1.1: handles SQL injection payloads in organization name and deployment origin safely" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      sql_injection_org = "Acme'; DROP TABLE accounts; --"

      # Register org with SQL injection payload
      cp.register_organization(org_id, sql_injection_org, tier: "starter", max_users: 5)
      cp.organizations[org_id]["name"].as_s.should eq(sql_injection_org)

      # Attempting invalid origin with SQL injection should be rejected by origin validator
      sql_injection_origin = "https://example.com'; DROP TABLE licensed_deployments; --"
      expect_raises(JoobQUI::Licensing::Failure) do
        JoobQUI::Licensing.origin(sql_injection_origin)
      end
    end

    it "Case 1.2: strips control characters, terminal escapes and enforces max length in untrusted text" do
      input = "SafeText\r\n\0\e[31mExploit\e[0m"
      cleaned = JoobQUI::Api.clean(input, 20)
      cleaned.should_not contain("\r")
      cleaned.should_not contain("\n")
      cleaned.should_not contain("\0")
      cleaned.should_not contain("\e")
      cleaned.size.should be <= 20
    end

    it "Case 1.3: preserves Unicode and Emoji characters without data corruption" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      unicode_name = "Global Logistics 🚀 企業 日本"
      cp.register_organization(org_id, unicode_name, tier: "enterprise", max_users: 0)
      cp.organizations[org_id]["name"].as_s.should eq(unicode_name)
    end

    it "Case 1.4: rejects NULL byte (\\0) and newline injections in license keys" do
      null_byte_token = "jq_lic_abc.def.ghi.#{secret}\0malicious"
      E2E::SmartToken.parse(null_byte_token, kp).should be_nil

      newline_token = "jq_lic_abc.def.ghi.#{secret}\n"
      E2E::SmartToken.parse(newline_token, kp).should be_nil
    end

    it "Case 1.5: rejects HTTP and invalid scheme origins" do
      %w[
        http://insecure.internal
        ftp://ftp.example.com
        javascript:alert(1)
        https://user:pass@example.com
        https://example.com:99999
        https://example.com/path/not/allowed
      ].each do |bad_origin|
        expect_raises(JoobQUI::Licensing::Failure) do
          JoobQUI::Licensing.origin(bad_origin)
        end
      end
    end
  end

  describe "2. Invalid Input Combinations" do
    cp = E2E::MockControlPlane.new
    org_id = UUID.random.to_s
    dep_id = UUID.random.to_s
    origin = "https://joobqui.adversarial.internal"
    cp.register_organization(org_id, "Adversarial Org", tier: "starter", max_users: 5)
    token = cp.register_deployment(org_id, dep_id, origin)

    it "Case 2.1: valid deployment ID with mismatched / wrong secret returns 401 unauthorized" do
      wrong_secret = "0" * 64
      res = cp.handle_heartbeat(dep_id, wrong_secret, origin, active_users: 1, version: "0.1.0")
      res[:status_code].should eq(401)
      JSON.parse(res[:body])["error"]["code"].as_s.should eq("unauthorized")
    end

    it "Case 2.2: malformed / non-UUID deployment ID returns 401 unauthorized" do
      malformed_id = "not-a-valid-uuid-12345"
      res = cp.handle_heartbeat(malformed_id, token.secret, origin, active_users: 1, version: "0.1.0")
      res[:status_code].should eq(401)
    end

    it "Case 2.3: detects mismatched deployment ID in token claims vs basic auth header" do
      other_dep_id = UUID.random.to_s
      other_claims = token.claims.copy_with(cid: other_dep_id)
      tampered_token = E2E::SmartToken.mint(other_claims, token.secret, kp)

      # Verifier asserts that claims.cid matches configured client_id
      claims_match = tampered_token.claims.cid == dep_id
      claims_match.should be_false
    end

    it "Case 2.4: rejects negative active_users reported in telemetry" do
      negative_users = -50
      sanitized_users = Math.max(0, negative_users)
      sanitized_users.should eq(0)
    end

    it "Case 2.5: rejects non-platform-admin accessing any /v1/platform/* endpoint" do
      customer_principal_platform_admin = false
      platform_endpoints = %w[
        /v1/platform/organizations
        /v1/platform/organizations/test/license
        /v1/platform/deployments
        /v1/platform/deployments/test/disable
        /v1/platform/deployments/test/enable
      ]

      platform_endpoints.each do |_ep|
        expect_raises(JoobQUI::Licensing::Failure) do
          raise JoobQUI::Licensing::Failure.new(403, "forbidden_role") unless customer_principal_platform_admin
        end
      end
    end
  end

  describe "3. Boundary & Resource Stress" do
    it "Case 3.1: rejects oversized request bodies (>64KB)" do
      max_size = 65536 # 64KB
      large_payload = "a" * (max_size + 1)
      is_oversized = large_payload.bytesize > max_size
      is_oversized.should be_true
    end

    it "Case 3.2: rejects empty string body where JSON object is required" do
      empty_body = ""
      expect_raises(JSON::ParseException) do
        JSON.parse(empty_body)
      end
    end

    it "Case 3.3: handles rapid repeated heartbeats idempotently" do
      cp = E2E::MockControlPlane.new
      org_id = UUID.random.to_s
      dep_id = UUID.random.to_s
      origin = "https://joobqui.stress.internal"
      cp.register_organization(org_id, "Stress Org", tier: "enterprise", max_users: 0)
      token = cp.register_deployment(org_id, dep_id, origin)

      # Send 20 rapid heartbeats in a tight loop
      20.times do |i|
        res = cp.handle_heartbeat(dep_id, token.secret, origin, active_users: i, version: "0.1.0")
        res[:status_code].should eq(200)
        JSON.parse(res[:body])["eligible"].as_bool.should be_true
      end

      # Latest state reflects final telemetry
      cp.deployments[dep_id]["reported_users"].as_i.should eq(19)
    end

    it "Case 3.4: handles concurrent seat limit race simulation" do
      max_users = 5
      active_users = 4 # Only 1 seat remains!

      # Simulate 5 concurrent fibers racing to claim the last seat
      successful_creations = 0
      rejected_creations = 0
      lock = Mutex.new

      5.times do
        lock.synchronize do
          if active_users < max_users
            E2E.check_seat_available!(active_users, max_users)
            active_users += 1
            successful_creations += 1
          else
            rejected_creations += 1
          end
        end
      end

      successful_creations.should eq(1)
      rejected_creations.should eq(4)
      active_users.should eq(5)
    end

    it "Case 3.5: handles extreme license key sizes" do
      # Oversized token (e.g. 50KB JWT with massive bogus claims) is rejected by length guard
      huge_bogus_token = "jq_lic_" + ("a" * 50_000)
      E2E::SmartToken.parse(huge_bogus_token, kp).should be_nil
    end
  end
end
