module JoobQUI::Licensing
  # How a self-hosted server connects to its organization's licence.
  #
  # Device code (RFC 8628 style): the server asks for a pair of codes (`device_authorize`), shows the short user code to
  # its admin and polls with the long device code (`device_token`); an org admin approves or denies the user code on the
  # portal (`device_lookup`, `device_decide`). Enrollment token: an org admin makes a short-lived token
  # (`create_enrollment_token`) that a server started unattended presents itself (`enroll_with_token`).
  #
  # Either way the deployment is registered, or reconnected with a new secret, only when the server collects its licence
  # (`connect_deployment`): an approval that is never redeemed takes no slot and rotates nothing, and the licence is
  # minted then and handed out once; it is never stored.
  class Ledger
    record DeviceAuthorization, device_code : String, user_code : String, expires_in : Int32, interval : Int32 do
      def inspect(io : IO) : Nil
        io << "DeviceAuthorization([redacted])"
      end
    end

    # What the approval page shows about a pending request.
    record DeviceRequest, user_code : String, origin : String, name : String, software_version : String,
      client_ip : String?, expires_at : Time, reconnect : Bool, reconnect_name : String?, eligible : Bool, disabled : Bool

    record Connection, deployment : Deployment, license_key : String, reconnect : Bool do
      def inspect(io : IO) : Nil
        io << "Connection(" << deployment.id << ", [redacted])"
      end
    end

    record EnrollmentToken, id : UUID, name : String, hint : String, allowed_origin : String?, max_uses : Int32,
      uses : Int32, expires_at : Time, revoked : Bool, created_at : Time, last_used_at : Time? do
      include JSON::Serializable

      def active?(now : Time = Time.utc) : Bool
        !revoked && uses < max_uses && expires_at > now
      end
    end

    DEVICE_LIFETIME  =  600
    DEVICE_INTERVAL  =    5
    SLOW_DOWN_STEP   =    5
    MAX_INTERVAL     =   60
    PENDING_PER_HOST =   20
    PENDING_TOTAL    = 5000
    # Pending requests for one server address when the caller's own address cannot be trusted.
    PENDING_PER_ORIGIN =   5
    UNPOLLED_LIFETIME  = 120
    # No vowels (no words), no 0/O, 1/I/L confusion: 20^8 ≈ 2.6·10^10 codes.
    USER_CODE_ALPHABET = "BCDFGHJKMNPQRSTVWXZ2"
    TOKEN_PREFIX       = "jq_enroll_"
    # Characters of the random part kept to recognise a token in the list (12 bits of its 256).
    HINT_CHARS        =  2
    MAX_ACTIVE_TOKENS = 50

    property notices : LicenceNotices? = nil

    # The user code as the admin may type it (any case, with or without the dash or spaces), normalized; nil when it
    # cannot be one.
    def self.user_code(raw : String) : String?
      code = raw.upcase.gsub(/[\s-]/, "")
      code.size == 8 && code.each_char.all? { |char| USER_CODE_ALPHABET.includes?(char) } ? code : nil
    end

    def self.format_user_code(code : String) : String
      "#{code[0, 4]}-#{code[4, 4]}"
    end

    # Step 1 (public): a server asks to be connected. Records what it declares and where the request came from.
    # *client_ip* is recorded for the approval page; *trusted_ip* says it really is the caller's (a configured client
    # address header), and only then caps the pending requests of one address. Without it every caller behind a proxy
    # would share one address, so only the global ceiling applies.
    def device_authorize(origin : String, name : String, software_version : String, public_key : String?, client_ip : String?, trusted_ip : Bool = true) : DeviceAuthorization
      normalized = Licensing.origin(origin)
      key = public_key.try(&.presence).try { |raw| InstallationKey.normalize_public_key(raw) || raise Failure.new(422, "invalid_installation_key") }
      # Shown to the approving admin only when it is really the caller's address (else it is a proxy's).
      ip = trusted_ip ? client_ip.try { |value| value.bytesize <= 64 ? value : nil } : nil
      trusted_ip = false if ip.nil?
      @db.exec("DELETE FROM licensed_device_requests WHERE expires_at < now() - interval '1 hour'")
      # A request its server never polled within two minutes is abandoned (a real server polls every few seconds): it
      # expires then, so a flood of requests nobody polls does not hold the caps for ten minutes.
      @db.exec("UPDATE licensed_device_requests SET expires_at=now() WHERE status='pending' AND last_polled_at IS NULL AND created_at < now() - make_interval(secs => $1)", UNPOLLED_LIFETIME)
      if trusted_ip
        pending = @db.query_one("SELECT count(*) FROM licensed_device_requests WHERE client_ip IS NOT DISTINCT FROM $1 AND status='pending' AND expires_at > now()", ip, as: Int64)
        raise Failure.new(429, "too_many_pending_requests") if pending >= PENDING_PER_HOST
      else
        # Without a trusted address one source could fill the global cap: cap the requests for one address instead.
        pending = @db.query_one("SELECT count(*) FROM licensed_device_requests WHERE origin=$1 AND status='pending' AND expires_at > now()", normalized, as: Int64)
        raise Failure.new(429, "too_many_pending_requests") if pending >= PENDING_PER_ORIGIN
      end
      total = @db.query_one("SELECT count(*) FROM licensed_device_requests WHERE status='pending' AND expires_at > now()", as: Int64)
      raise Failure.new(429, "too_many_pending_requests") if total >= PENDING_TOTAL
      device_code = Random::Secure.urlsafe_base64(32, padding: false)
      3.times do
        user_code = String.build { |io| 8.times { io << USER_CODE_ALPHABET[Random::Secure.rand(USER_CODE_ALPHABET.size)] } }
        begin
          @db.exec(
            "INSERT INTO licensed_device_requests(device_hash, user_code_hash, origin, name, software_version, client_ip, public_key, interval_seconds, expires_at) " \
            "VALUES ($1,$2,$3,$4,$5,$6,$7,$8, now() + make_interval(secs => $9))",
            sha(device_code), sha(user_code), normalized, clean(name, 100), clean(software_version, 64), ip, key, DEVICE_INTERVAL, DEVICE_LIFETIME)
          return DeviceAuthorization.new(device_code, Ledger.format_user_code(user_code), DEVICE_LIFETIME, DEVICE_INTERVAL)
        rescue CQL::Postgres::UniqueViolation
          # A user code already in use (vanishingly rare): draw another.
        end
      end
      raise Failure.new(503, "device_authorization_unavailable")
    end

    # Step 2a (org admin): what is being approved. A code that is unknown, expired or already decided is the same 404.
    def device_lookup(actor : Actor, raw_code : String) : DeviceRequest
      person_admin!(actor)
      code = Ledger.user_code(raw_code) || raise Failure.new(404, "invalid_user_code")
      row = @db.query_one?(
        "SELECT origin, name, software_version, client_ip, expires_at FROM licensed_device_requests WHERE user_code_hash=$1 AND status='pending' AND expires_at > now()",
        sha(code), as: {String, String, String, String?, Time}) || raise Failure.new(404, "invalid_user_code")
      origin, name, version, ip, expires_at = row
      existing = @db.query_one?("SELECT name, disabled_at IS NULL, platform_disabled_at IS NOT NULL FROM licensed_deployments WHERE organization_id=$1 AND origin=$2",
        actor.organization_id, origin, as: {String, Bool, Bool})
      reconnect = !existing.nil? && existing[1]
      DeviceRequest.new(Ledger.format_user_code(code), origin, name, version, ip, expires_at, reconnect,
        reconnect ? existing.try(&.[0]) : nil, eligible?(actor.organization_id), !existing.nil? && existing[2])
    end

    # Step 2b (org admin): approve or deny. Binds the request to the admin's organization and account; a request that
    # is not pending any more cannot be decided again (by this organization or another).
    def device_decide(actor : Actor, raw_code : String, approve : Bool) : DeviceRequest
      request = device_lookup(actor, raw_code)
      if approve
        raise Failure.new(402, "paid_license_required") unless request.eligible
        raise Failure.new(403, "deployment_disabled") if request.disabled
      end
      code = Ledger.user_code(raw_code).not_nil!
      @db.transaction do |tx|
        c = tx.connection
        changed = c.exec(
          "UPDATE licensed_device_requests SET status=$2, organization_id=$3, account_id=$4, decided_at=now() WHERE user_code_hash=$1 AND status='pending' AND expires_at > now()",
          sha(code), approve ? "approved" : "denied", actor.organization_id, actor.account_id).rows_affected
        raise Failure.new(404, "invalid_user_code") if changed.zero?
        audit(c, actor, approve ? "license.device.approve" : "license.device.deny", request.origin)
      end
      request
    end

    # Step 3 (public, the server polling): the outcome for *device_code*. Raises the RFC 8628 errors as 400 failures;
    # on approval connects the deployment and returns its licence, once.
    def device_token(device_code : String) : {Connection, String}
      raise Failure.new(400, "invalid_grant") unless /\A[A-Za-z0-9_-]{43}\z/.matches?(device_code)
      step = nil.as(Failure | {Connection, String?, String}?)
      # Pending, slow_down and the like are answers, not errors: the transaction commits what they record (the poll
      # time, a longer interval). A connection that fails (limit reached, disabled) raises and changes nothing.
      begin
        @db.transaction { |tx| step = poll_step(tx.connection, sha(device_code)) }
      rescue ex : Failure
        # The redemption failed and rolled back; the poll still counts, so polling faster still gets slow_down.
        @db.exec("UPDATE licensed_device_requests SET last_polled_at=now() WHERE device_hash=$1", sha(device_code))
        # An approval for a server that must not be replaced is spent, so it cannot be redeemed after the admin disables
        # the running server.
        @db.exec("UPDATE licensed_device_requests SET status='denied' WHERE device_hash=$1 AND status='approved'", sha(device_code)) if ex.code == "installation_key_mismatch"
        raise ex
      end
      case result = step
      when Failure
        raise result
      when Tuple
        connection, ip, approver = result
        notify(connection, connection.reconnect ? "reconnected" : "connected", ip, "#{approver} (device code)")
        {connection, organization_name(connection.deployment.organization_id)}
      else
        raise Failure.new(400, "invalid_grant")
      end
    end

    private def poll_step(c : DB::Connection, device_hash : String) : Failure | {Connection, String?, String}
      row = c.query_one?(
        "SELECT status, expires_at > now(), last_polled_at IS NOT NULL AND last_polled_at > now() - make_interval(secs => interval_seconds), " \
        "organization_id, account_id, origin, name, public_key, client_ip FROM licensed_device_requests WHERE device_hash=$1 FOR UPDATE",
        device_hash, as: {String, Bool, Bool, UUID?, Int64?, String, String, String?, String?})
      return Failure.new(400, "invalid_grant") unless row
      status, fresh, too_soon, org, account, origin, name, key, ip = row
      return Failure.new(400, "invalid_grant") if status == "redeemed"
      return Failure.new(400, "expired_token") unless fresh
      return Failure.new(400, "access_denied") if status == "denied"
      if too_soon
        c.exec("UPDATE licensed_device_requests SET interval_seconds=LEAST(interval_seconds + $2, $3), last_polled_at=now() WHERE device_hash=$1", device_hash, SLOW_DOWN_STEP, MAX_INTERVAL)
        return Failure.new(400, "slow_down")
      end
      c.exec("UPDATE licensed_device_requests SET last_polled_at=now() WHERE device_hash=$1", device_hash)
      return Failure.new(400, "authorization_pending") if status == "pending" || org.nil? || account.nil?
      # The approver must still be an admin of the organization when the server collects its licence.
      approver = c.query_one?(
        "SELECT a.email FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND m.role='admin' AND a.active=true",
        org, account, as: String)
      unless approver
        c.exec("UPDATE licensed_device_requests SET status='denied' WHERE device_hash=$1", device_hash)
        return Failure.new(400, "access_denied")
      end
      connection = connect_deployment(c, org, "account:#{account}", origin, name, key)
      c.exec("UPDATE licensed_device_requests SET status='redeemed' WHERE device_hash=$1", device_hash)
      {connection, ip, approver}
    end

    # Makes an enrollment token for the actor's organization: shown once, kept as its hash.
    def create_enrollment_token(actor : Actor, name : String, allowed_origin : String?, hours : Int32, max_uses : Int32) : {EnrollmentToken, String}
      person_admin!(actor)
      raise Failure.new(422, "invalid_enrollment_token_request") unless (1..168).includes?(hours) && (1..10).includes?(max_uses)
      raise Failure.new(402, "paid_license_required") unless eligible?(actor.organization_id)
      origin = allowed_origin.try(&.strip.presence).try { |value| Licensing.origin(value) }
      token = "#{TOKEN_PREFIX}#{Random::Secure.urlsafe_base64(32, padding: false)}"
      id = UUID.random
      record = nil.as(EnrollmentToken?)
      @db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74824))", actor.organization_id.to_s)
        active = c.query_one("SELECT count(*) FROM licensed_enrollment_tokens WHERE organization_id=$1 AND revoked_at IS NULL AND uses < max_uses AND expires_at > now()", actor.organization_id, as: Int64)
        raise Failure.new(409, "too_many_enrollment_tokens") if active >= MAX_ACTIVE_TOKENS
        created, expires = c.query_one(
          "INSERT INTO licensed_enrollment_tokens(id, organization_id, token_hash, hint, name, allowed_origin, max_uses, expires_at, created_by) " \
          "VALUES ($1,$2,$3,$4,$5,$6,$7, now() + make_interval(hours => $8), $9) RETURNING created_at, expires_at",
          id, actor.organization_id, sha(token), token[0, TOKEN_PREFIX.size + HINT_CHARS], clean(name, 100), origin, max_uses, hours, actor.account_id, as: {Time, Time})
        audit(c, actor, "license.enrollment_token.create", id.to_s)
        record = EnrollmentToken.new(id, clean(name, 100), token[0, TOKEN_PREFIX.size + HINT_CHARS], origin, max_uses, 0, expires, false, created, nil)
      end
      created = record.not_nil!
      email = @db.query_one?("SELECT email FROM accounts WHERE id=$1", actor.account_id, as: String) || "account #{actor.account_id}"
      notices.try &.notify(LicenceNotices::Notice.new("token_created", actor.organization_id, [
        {"Token", created.name.empty? ? created.hint + "…" : "#{created.name} (#{created.hint}…)"},
        {"Allowed address", origin || "any"},
        {"Uses", max_uses.to_s},
        {"Expires", created.expires_at.to_s("%Y-%m-%d %H:%M UTC")},
        {"Created by", email},
      ]))
      {created, token}
    end

    def enrollment_tokens(actor : Actor) : Array(EnrollmentToken)
      person_admin!(actor)
      @db.query_all(
        "SELECT id, name, hint, allowed_origin, max_uses, uses, expires_at, revoked_at IS NOT NULL, created_at, last_used_at FROM licensed_enrollment_tokens " \
        "WHERE organization_id=$1 AND (expires_at > now() - interval '7 days' OR revoked_at > now() - interval '7 days') ORDER BY created_at DESC LIMIT 100",
        actor.organization_id) do |rs|
        EnrollmentToken.new(rs.read(UUID), rs.read(String), rs.read(String), rs.read(String?), rs.read(Int32), rs.read(Int32),
          rs.read(Time), rs.read(Bool), rs.read(Time), rs.read(Time?))
      end
    end

    def revoke_enrollment_token(actor : Actor, id : UUID) : Nil
      person_admin!(actor)
      @db.transaction do |tx|
        c = tx.connection
        changed = c.exec("UPDATE licensed_enrollment_tokens SET revoked_at=COALESCE(revoked_at, now()) WHERE id=$1 AND organization_id=$2", id, actor.organization_id).rows_affected
        raise Failure.new(404, "enrollment_token_not_found") if changed.zero?
        audit(c, actor, "license.enrollment_token.revoke", id.to_s)
      end
    end

    # A server presenting an enrollment token (public): checks it under a row lock, connects the deployment in the same
    # transaction and counts the use. A connection that fails (limit reached, disabled) spends no use. Every problem
    # with the token itself is the same `invalid_enrollment_token`.
    def enroll_with_token(token : String, origin : String, name : String, public_key : String?, client_ip : String?) : {Connection, String}
      invalid = Failure.new(401, "invalid_enrollment_token")
      raise invalid unless /\A#{TOKEN_PREFIX}[A-Za-z0-9_-]{43}\z/.matches?(token)
      normalized = Licensing.origin(origin)
      # Mandatory here: a server that connects unattended always signs its check-ins.
      key = InstallationKey.normalize_public_key(public_key) || raise Failure.new(422, "invalid_installation_key")
      connection = nil.as(Connection?)
      hint = ""
      @db.transaction do |tx|
        c = tx.connection
        row = c.query_one?(
          "SELECT id, organization_id, allowed_origin, uses < max_uses AND expires_at > now() AND revoked_at IS NULL, hint FROM licensed_enrollment_tokens WHERE token_hash=$1 FOR UPDATE",
          sha(token), as: {UUID, UUID, String?, Bool, String}) || raise invalid
        id, org, allowed, usable, hint = row
        raise invalid unless usable && (allowed.nil? || allowed == normalized)
        # A token for any address only creates servers: replacing the credentials of a running one needs a token made
        # for that address.
        connection = connect_deployment(c, org, "enrollment_token:#{id}", normalized, clean(name, 100), key, reconnect_allowed: !allowed.nil?)
        c.exec("UPDATE licensed_enrollment_tokens SET uses=uses+1, last_used_at=now() WHERE id=$1", id)
      end
      result = connection.not_nil!
      notify(result, result.reconnect ? "reconnected" : "enrolled", client_ip, "enrollment token #{hint}…")
      {result, organization_name(result.deployment.organization_id)}
    end

    # Registers the deployment at *origin* for *org*, or reconnects the active one there (a new secret now, its old
    # sign-ins end), within the caller's transaction, and mints its licence. A deployment the platform disabled stays
    # disabled (403); one the organization disabled is revived. *public_key* becomes the installation key its check-ins
    # must be signed with.
    def connect_deployment(c : DB::Connection, org : UUID, actor_label : String, origin : String, name : String, public_key : String?,
                           reconnect_allowed : Bool = true) : Connection
      raise Failure.new(402, "paid_license_required") unless paid?(org, c)
      c.exec("SELECT pg_advisory_xact_lock(hashtextextended($1,74822))", org.to_s)
      secret = Random::Secure.hex(32)
      existing = c.query_one?(
        "SELECT id, disabled_at IS NULL, platform_disabled_at IS NOT NULL, name, installation_key FROM licensed_deployments WHERE organization_id=$1 AND origin=$2 FOR UPDATE",
        org, origin, as: {UUID, Bool, Bool, String, String?})
      raise Failure.new(403, "deployment_disabled") if existing && existing[2]
      reconnect = !existing.nil? && existing[1]
      raise Failure.new(409, "deployment_already_connected") if reconnect && !reconnect_allowed
      # A server whose check-ins are signed is never moved back to the secret alone.
      raise Failure.new(422, "installation_key_required") if existing && existing[4] && public_key.nil?
      # A running server keeps its key: another one may take its place only after an admin disables the deployment.
      raise Failure.new(409, "installation_key_mismatch") if reconnect && existing && public_key != existing[4]
      unless reconnect
        allowed = c.query_one?("SELECT max_deployments FROM billing_accounts WHERE organization_id=$1", org, as: Int32).try { |n| n > 0 ? n : nil } || @max_deployments
        active = c.query_one("SELECT count(*) FROM licensed_deployments WHERE organization_id=$1 AND disabled_at IS NULL", org, as: Int64)
        raise Failure.new(409, "deployment_limit_reached") if active >= allowed
      end
      label = name.presence || existing.try(&.[3]) || ""
      id = existing.try(&.[0]) || UUID.random
      if existing
        switch_secret(c, id, sha(secret))
        c.exec("UPDATE licensed_deployments SET disabled_at=NULL, auth_protocol='authly', name=$2, installation_key=$3, anomaly_flags=NULL, anomaly_seen_at=NULL WHERE id=$1", id, label, public_key)
      else
        c.exec("INSERT INTO licensed_deployments(id, organization_id, origin, secret_hash, auth_protocol, name, installation_key) VALUES($1,$2,$3,$4,'authly',$5,$6)",
          id, org, origin, sha(secret), label, public_key)
      end
      action = reconnect ? "license.deployment.reconnect" : "license.deployment.connect"
      Records::ControlAudit.insert(c).values(organization_id: org.to_s, actor: actor_label, action: "#{action}:#{id}", outcome: "success").commit
      deployment = Deployment.new(id, org, origin, false, label, signed_checkins: !public_key.nil?)
      Connection.new(deployment, mint_license(c, org, id, origin, secret), reconnect)
    end

    # Whether *org* may connect a server now, read in the caller's transaction. Unlike `eligible?` it does not need billing
    # evidence read within the last 90 seconds: a token is redeemed, or an approved code collected, long after an admin
    # acted, on public routes that refresh billing first when they can (`Billing#refresh`), as a check-in does. It is
    # the check-in's rule: active, paid until a later time, no financial hold.
    def paid?(org : UUID, c : DB::Connection | DB::Database = @db) : Bool
      c.query_one?("SELECT true FROM billing_accounts WHERE organization_id=$1 AND state='active' AND paid_until > now() AND financial_hold=false", org, as: Bool) == true
    end

    # The organization a token or an approved device code belongs to, so the public routes can refresh its billing
    # evidence before redeeming. Nil when unknown (the redemption then refuses on its own).
    def token_organization(token : String) : UUID?
      return nil unless token.starts_with?(TOKEN_PREFIX) && token.bytesize <= 64
      @db.query_one?("SELECT organization_id FROM licensed_enrollment_tokens WHERE token_hash=$1", sha(token), as: UUID)
    end

    def device_organization(device_code : String) : UUID?
      return nil unless device_code.bytesize <= 64
      @db.query_one?("SELECT organization_id FROM licensed_device_requests WHERE device_hash=$1 AND status='approved'", sha(device_code), as: UUID)
    end

    # The licence key of deployment *id* with *secret*, from the organization's billing row.
    private def mint_license(c : DB::Connection, org : UUID, id : UUID, origin : String, secret : String) : String
      row = c.query_one?("SELECT tier, max_users, max_deployments, sso_allowed, paid_until FROM billing_accounts WHERE organization_id=$1",
        org, as: {String, Int32, Int32, Bool, Time?}) || raise Failure.new(402, "paid_license_required")
      claims = EntitlementClaims.new(
        iss: @identity_runtime.settings.issuer, org: org.to_s, cid: id.to_s, origin: origin, tier: row[0], max_users: row[1],
        max_deployments: row[2] > 0 ? row[2] : @max_deployments, sso_allowed: row[3], iat: Time.utc.to_unix,
        exp: (row[4] || Time.utc + 30.days).to_unix)
      SmartToken.mint(claims, secret, @identity_runtime.settings.signing_key, @identity_runtime.settings.key_id)
    end

    private def notify(connection : Connection, kind : String, client_ip : String?, approved_by : String) : Nil
      deployment = connection.deployment
      notices.try &.notify(LicenceNotices::Notice.new(kind, deployment.organization_id, [
        {"Server", deployment.name.presence || "(no name)"},
        {"Address", deployment.origin},
        {"Requested from", client_ip || "not available (no trusted client address)"},
        {"Time", Time.utc.to_s("%Y-%m-%d %H:%M UTC")},
        {"Approved by", approved_by},
      ]))
    end

    private def organization_name(org : UUID) : String
      @db.query_one?("SELECT name FROM organizations WHERE id=$1", org, as: String) || ""
    end

    # An org admin acting themselves: not an environment-scoped credential, not a machine client.
    def person_admin!(actor : Actor) : Nil
      admin(actor)
      raise Failure.new(403, "person_required") unless actor.person
    end

    private def clean(value : String, max : Int32) : String
      text = value.gsub(/[[:cntrl:]]/, "").strip
      text.size > max ? text[0, max] : text
    end
  end
end
