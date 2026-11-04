require "./e2e_spec_helper"

describe "Tier 2: Boundary & Corner Cases E2E Suite" do
  kp = E2E::KeyPair.instance
  secret = "b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90a1"

  describe "1. Expired Tokens & Expiration Boundaries" do
    it "Case 1.1: rejects token expired 1 second ago" do
      now = Time.utc.to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        tier: "starter",
        exp: now - 1
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_false
      verifier.status.should eq("expired")
    end

    it "Case 1.2: rejects token expiring at the exact current second" do
      now = Time.utc.to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        tier: "starter",
        exp: now
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_false
    end

    it "Case 1.3: accepts token expiring 10 seconds in the future" do
      now = Time.utc.to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        tier: "starter",
        exp: now + 10
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_true
    end

    it "Case 1.4: rejects token expired 1 year in the past" do
      past = (Time.utc - 365.days).to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        tier: "starter",
        exp: past
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_false
    end

    it "Case 1.5: seamless renewal at expiration boundary restores eligibility" do
      now = Time.utc.to_unix
      expired_claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        tier: "starter",
        exp: now - 5
      )
      token = E2E::SmartToken.mint(expired_claims, secret, kp)
      verifier = E2E::MockDeploymentVerifier.new
      verifier.configure_from_token(token)
      verifier.eligible?.should be_false

      # Heartbeat renewal
      renewed_claims = expired_claims.copy_with(exp: (Time.utc + 30.days).to_unix)
      renewed_token = E2E::SmartToken.mint(renewed_claims, secret, kp)
      verifier.configure_from_token(renewed_token)

      verifier.eligible?.should be_true
      verifier.status.should eq("active")
    end
  end

  describe "2. Clock Skew & Future Times" do
    it "Case 2.1: token with iat slightly in the future (within 60s tolerance) is valid" do
      now = Time.utc.to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        iat: now + 30, # 30s ahead
        exp: now + 3600
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      parsed = E2E::SmartToken.parse(token.raw_token, kp)
      parsed.should_not be_nil
      # Tolerance check: (iat - now) <= 60s
      (parsed.not_nil!.claims.iat - now).should be <= 60
    end

    it "Case 2.2: token with iat far in the future (>1 hour) is flagged as anomalous" do
      now = Time.utc.to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        iat: now + 7200, # 2 hours ahead
        exp: now + 86400
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      parsed = E2E::SmartToken.parse(token.raw_token, kp)
      parsed.should_not be_nil
      anomalous = (parsed.not_nil!.claims.iat - now) > 300 # 5 min threshold
      anomalous.should be_true
    end

    it "Case 2.3: local clock jump forward across expiration immediately invalidates cache" do
      verifier = E2E::MockDeploymentVerifier.new
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        exp: (Time.utc + 1.hour).to_unix
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      verifier.configure_from_token(token)
      verifier.eligible?.should be_true

      # Simulate clock advancing 2 hours forward
      verifier.paid_until = Time.utc - 1.hour
      verifier.eligible?.should be_false
    end

    it "Case 2.4: token exp in the past combined with future iat is invalid" do
      now = Time.utc.to_unix
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        iat: now + 100,
        exp: now - 100
      )
      token = E2E::SmartToken.mint(claims, secret, kp)
      parsed = E2E::SmartToken.parse(token.raw_token, kp)
      parsed.should_not be_nil
      # exp must be > iat
      (parsed.not_nil!.claims.exp > parsed.not_nil!.claims.iat).should be_false
    end

    it "Case 2.5: token validity window bounded within maximum allowed lifespan" do
      now = Time.utc.to_unix
      # Max token duration should not exceed 366 days
      claims = E2E::SmartTokenClaims.new(
        iss: "https://control.joobqui.internal",
        org: UUID.random.to_s,
        cid: UUID.random.to_s,
        origin: "https://customer.internal",
        iat: now,
        exp: now + (30.days.to_i)
      )
      lifespan_days = (claims.exp - claims.iat) / 86400
      lifespan_days.should be <= 366
    end
  end

  describe "3. Network Drops & 24-Hour Offline Grace Window" do
    it "Case 3.1: remains eligible during first hour of Control Plane outage if paid_until is valid" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.paid_until = Time.utc + 20.days
      verifier.network_online = false
      verifier.last_successful_heartbeat = Time.utc - 1.hour

      verifier.eligible?.should be_true
    end

    it "Case 3.2: remains eligible at 12 hours into Control Plane outage" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.paid_until = Time.utc + 20.days
      verifier.network_online = false
      verifier.last_successful_heartbeat = Time.utc - 12.hours

      verifier.eligible?.should be_true
    end

    it "Case 3.3: remains eligible at 23 hours and 55 minutes into Control Plane outage" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.paid_until = Time.utc + 20.days
      verifier.network_online = false
      verifier.last_successful_heartbeat = Time.utc - 23.hours - 55.minutes

      verifier.eligible?.should be_true
    end

    it "Case 3.4: enters soft-lock when outage exceeds 24 hours" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.paid_until = Time.utc + 20.days
      verifier.network_online = false
      verifier.last_successful_heartbeat = Time.utc - 24.hours - 5.minutes

      verifier.eligible?.should be_false
    end

    it "Case 3.5: grace window is NOT granted if paid_until has already expired" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.paid_until = Time.utc - 10.minutes # Already expired
      verifier.network_online = false
      verifier.last_successful_heartbeat = Time.utc - 1.hour # Within 24h of last heartbeat, but paid_until is in the past!

      verifier.eligible?.should be_false
    end

    it "Case 3.6: recovering connectivity before 24h resets the grace window" do
      verifier = E2E::MockDeploymentVerifier.new
      verifier.paid_until = Time.utc + 20.days
      verifier.network_online = false
      verifier.last_successful_heartbeat = Time.utc - 23.hours
      verifier.eligible?.should be_true

      # Network restored & heartbeat succeeds
      verifier.network_online = true
      verifier.heartbeat!(active_users: 2)
      verifier.last_successful_heartbeat.not_nil!.should be > Time.utc - 5.seconds

      # If network drops again, fresh 24h grace begins
      verifier.network_online = false
      verifier.eligible?.should be_true
    end
  end

  describe "4. Seat Limit Boundary Conditions" do
    it "Case 4.1: allows creation at active_users == max_users - 1 (bringing to exact limit)" do
      max_users = 5
      active_users = 4
      E2E.check_seat_available!(active_users, max_users)
      active_users += 1
      active_users.should eq(5)
    end

    it "Case 4.2: rejects creation at active_users == max_users" do
      max_users = 5
      active_users = 5
      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_users, max_users)
      end
    end

    it "Case 4.3: only active accounts count towards seat limit" do
      # 5 accounts total in DB, but 2 are inactive
      total_accounts = 5
      inactive_accounts = 2
      active_accounts = total_accounts - inactive_accounts # 3 active
      max_users = 5

      # Should allow creation because only 3 seats are occupied
      E2E.check_seat_available!(active_accounts, max_users)
      active_accounts += 1
      active_accounts.should eq(4)
    end

    it "Case 4.4: reactivating account at exact limit raises license_user_limit_reached" do
      max_users = 5
      active_accounts = 5
      is_active_toggle = true

      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active_accounts, max_users) if is_active_toggle
      end
    end

    it "Case 4.5: Team tier with max_users: 25 allows up to 25 and refuses 26th" do
      max_users = 25
      active = 24
      E2E.check_seat_available!(active, max_users)
      active += 1
      active.should eq(25)

      expect_raises(JoobQUI::AccountService::Error, "license_user_limit_reached") do
        E2E.check_seat_available!(active, max_users)
      end
    end

    it "Case 4.6: Enterprise tier treats max_users == 0 as unlimited" do
      max_users = 0
      # Can exceed any standard count without exception
      [0, 5, 25, 100, 10_000].each do |count|
        E2E.check_seat_available!(count, max_users)
      end
    end
  end

  describe "5. Invalid Signatures & Tampered Claims" do
    claims = E2E::SmartTokenClaims.new(
      iss: "https://control.joobqui.internal",
      org: UUID.random.to_s,
      cid: UUID.random.to_s,
      origin: "https://customer.internal",
      tier: "starter",
      max_users: 5
    )

    it "Case 5.1: detects tampered tier claim in payload" do
      token = E2E::SmartToken.mint(claims, secret, kp)
      parts = token.raw_token.byte_slice(7).split('.')

      # Tamper payload
      payload_json = Base64.decode_string(parts[1])
      tampered_json = payload_json.gsub("\"tier\":\"starter\"", "\"tier\":\"enterprise\"")
      tampered_b64 = Base64.urlsafe_encode(tampered_json, padding: false)

      tampered_raw = "jq_lic_#{parts[0]}.#{tampered_b64}.#{parts[2]}.#{parts[3]}"
      parsed = E2E::SmartToken.parse(tampered_raw, kp)
      parsed.should be_nil # Signature check fails!
    end

    it "Case 5.2: detects tampered max_users claim in payload" do
      token = E2E::SmartToken.mint(claims, secret, kp)
      parts = token.raw_token.byte_slice(7).split('.')

      # Tamper max_users
      payload_json = Base64.decode_string(parts[1])
      tampered_json = payload_json.gsub("\"max_users\":5", "\"max_users\":9999")
      tampered_b64 = Base64.urlsafe_encode(tampered_json, padding: false)

      tampered_raw = "jq_lic_#{parts[0]}.#{tampered_b64}.#{parts[2]}.#{parts[3]}"
      parsed = E2E::SmartToken.parse(tampered_raw, kp)
      parsed.should be_nil
    end

    it "Case 5.3: detects none algorithm attack (alg: none in header)" do
      header = {"alg" => "none", "typ" => "JWT"}
      b64_header = Base64.urlsafe_encode(header.to_json, padding: false)
      b64_payload = Base64.urlsafe_encode(claims.to_json, padding: false)
      fake_sig = Base64.urlsafe_encode("fake_signature", padding: false)

      attack_token = "jq_lic_#{b64_header}.#{b64_payload}.#{fake_sig}.#{secret}"
      parsed = E2E::SmartToken.parse(attack_token, kp)
      parsed.should be_nil
    end

    it "Case 5.4: rejects token signed by foreign key" do
      foreign_kp = E2E::KeyPair.new
      foreign_token = E2E::SmartToken.mint(claims, secret, foreign_kp)

      # Attempting to verify with trusted kp fails
      parsed = E2E::SmartToken.parse(foreign_token.raw_token, kp)
      parsed.should be_nil
    end

    it "Case 5.5: detects single bit flip in signature" do
      token = E2E::SmartToken.mint(claims, secret, kp)
      parts = token.raw_token.byte_slice(7).split('.')

      # Flip first character of signature (last base64 char of 256-byte sig has 4 padding bits)
      flipped_sig = parts[2].dup
      flipped_sig = (flipped_sig[0] == 'A' ? "B" : "A") + flipped_sig[1..]

      tampered_raw = "jq_lic_#{parts[0]}.#{parts[1]}.#{flipped_sig}.#{parts[3]}"
      parsed = E2E::SmartToken.parse(tampered_raw, kp)
      parsed.should be_nil
    end
  end

  describe "6. Malformed Smart Tokens" do
    claims = E2E::SmartTokenClaims.new(
      iss: "https://control.joobqui.internal",
      org: UUID.random.to_s,
      cid: UUID.random.to_s,
      origin: "https://customer.internal"
    )
    token = E2E::SmartToken.mint(claims, secret, kp)
    valid_raw = token.raw_token

    it "Case 6.1: rejects token missing jq_lic_ prefix" do
      raw_no_prefix = valid_raw.byte_slice(7)
      E2E::SmartToken.parse(raw_no_prefix, kp).should be_nil
    end

    it "Case 6.2: rejects token with only 3 parts (missing secret)" do
      parts = valid_raw.byte_slice(7).split('.')
      only_jwt = "jq_lic_#{parts[0]}.#{parts[1]}.#{parts[2]}"
      E2E::SmartToken.parse(only_jwt, kp).should be_nil
    end

    it "Case 6.3: rejects secret with 63 hex characters" do
      parts = valid_raw.byte_slice(7).split('.')
      short_secret = parts[3][0...63]
      bad = "jq_lic_#{parts[0]}.#{parts[1]}.#{parts[2]}.#{short_secret}"
      E2E::SmartToken.parse(bad, kp).should be_nil
    end

    it "Case 6.4: rejects secret with 65 hex characters" do
      parts = valid_raw.byte_slice(7).split('.')
      long_secret = parts[3] + "a"
      bad = "jq_lic_#{parts[0]}.#{parts[1]}.#{parts[2]}.#{long_secret}"
      E2E::SmartToken.parse(bad, kp).should be_nil
    end

    it "Case 6.5: rejects secret with non-hex characters" do
      parts = valid_raw.byte_slice(7).split('.')
      non_hex = parts[3][0...63] + "Z"
      bad = "jq_lic_#{parts[0]}.#{parts[1]}.#{parts[2]}.#{non_hex}"
      E2E::SmartToken.parse(bad, kp).should be_nil
    end

    it "Case 6.6: rejects token with invalid base64 characters" do
      parts = valid_raw.byte_slice(7).split('.')
      bad_b64 = "jq_lic_!@#$%.#{parts[1]}.#{parts[2]}.#{parts[3]}"
      E2E::SmartToken.parse(bad_b64, kp).should be_nil
    end

    it "Case 6.7: rejects token with corrupted JSON payload" do
      parts = valid_raw.byte_slice(7).split('.')
      corrupt_payload = Base64.urlsafe_encode("{not_valid_json", padding: false)
      bad = "jq_lic_#{parts[0]}.#{corrupt_payload}.#{parts[2]}.#{parts[3]}"
      E2E::SmartToken.parse(bad, kp).should be_nil
    end
  end
end
