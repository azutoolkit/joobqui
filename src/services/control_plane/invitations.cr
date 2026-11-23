require "digest/sha256"
require "./recovery_mail"

module JoobQUI::ControlPlane
  # Invitations to join an organization. An admin names an address and a role; the portal mails a link, and the person
  # becomes a member only by accepting it while signed in to the account that owns that address. Nobody is added to an
  # organization without agreeing, and the admin's answer is the same whether or not the address has an account.
  #
  # The link carries a random token; the table keeps its SHA-256. An invitation ends when it is accepted, revoked,
  # replaced by a newer one for the same address, or 7 days old.
  class Invitations
    LIFETIME = 7.days
    # Mails an organization may cause in a day: an invitation reaches an address its owner never gave us.
    DAILY_LIMIT = 50

    def initialize(@db : DB::Database, @mailer : JoobQUI::SmtpClient?, @portal : String, @limits : RateLimiter,
                   @support : String = RecoveryMail::SUPPORT, @postal : String? = nil)
    end

    # From `SMTP_*`, like the account mails. Without an SMTP host nothing can be mailed and `ready?` is false.
    def self.from_env(db : DB::Database, portal : String, limits : RateLimiter, env = ENV) : Invitations
      host = env["SMTP_HOST"]?.try(&.strip.presence)
      support = env["SMTP_FROM"]?.try(&.strip.presence) || RecoveryMail::SUPPORT
      mailer = host.try do |name|
        JoobQUI::SmtpClient.new(name, (env["SMTP_PORT"]? || "587").to_i, JoobQUI::Identity::Settings.secret(env, "SMTP_USERNAME"),
          JoobQUI::Identity::Settings.secret(env, "SMTP_PASSWORD"), support, "JoobQ")
      end
      new(db, mailer, portal, limits, support, RecoveryMail.postal_address(env))
    end

    def ready? : Bool
      !@mailer.nil?
    end

    def self.digest(token : String) : String
      Digest::SHA256.hexdigest(token)
    end

    # Writes the invitation inside the caller's transaction and returns its id and the token to mail. An earlier
    # invitation of the same address to the same organization that is still open is revoked: one link works at a time.
    def issue(c : DB::Connection, organization : UUID, inviter : Int64, email : String, role : String) : {UUID, String}
      raise ApiFailure.new(503, "invitations_unavailable") unless ready?
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("invitations:#{organization}", DAILY_LIMIT, 86_400)
      c.exec("UPDATE organization_invitations SET revoked_at=now() WHERE organization_id=$1 AND email=$2 AND accepted_at IS NULL AND revoked_at IS NULL", organization, email)
      id = UUID.random
      token = Random::Secure.urlsafe_base64(32)
      c.exec("INSERT INTO organization_invitations(id,organization_id,email,role,token_hash,invited_by,expires_at) VALUES($1,$2,$3,$4,$5,$6,now()+make_interval(secs => $7))",
        id, organization, email, role, Invitations.digest(token), inviter, LIFETIME.total_seconds)
      {id, token}
    end

    # Mails the link, after the answer (so the admin cannot tell an address with an account by how long it takes) and
    # with the retries of the other portal mails. A failure is one log line without the address.
    def deliver(email : String, organization_name : String, token : String) : Nil
      mailer = @mailer || return
      mail = RecoveryMail.render("invitation", "#{@portal}/ui/?invitation=#{URI.encode_www_form(token)}", email, @support, @postal, organization: organization_name)
      Api::Background.run("invitation mail") do
        JoobQUI::SmtpClient.retrying { mailer.deliver(email, mail.subject, mail.html, mail.text) }
      rescue JoobQUI::SmtpClient::Error
        Log.warn { "invitation_delivery_failed" }
      end
    end

    # The open invitations of an organization, newest first (at most 100: the daily limit keeps the list short).
    def pending(organization : UUID) : String
      rows = @db.query_all("SELECT json_build_object('id',id::text,'email',email,'role',role,'created_at',created_at,'expires_at',expires_at)::text FROM organization_invitations WHERE organization_id=$1 AND accepted_at IS NULL AND revoked_at IS NULL AND expires_at > now() ORDER BY created_at DESC LIMIT 100", organization, as: String)
      {items: rows.map { |row| JSON.parse(row) }, observed_at: Time.utc.to_rfc3339}.to_json
    end

    def revoke(c : DB::Connection, organization : UUID, id : UUID) : Nil
      changed = c.exec("UPDATE organization_invitations SET revoked_at=now() WHERE id=$1 AND organization_id=$2 AND accepted_at IS NULL AND revoked_at IS NULL", id, organization).rows_affected
      raise ApiFailure.new(404, "invitation_not_found") if changed == 0
    end

    # What the link is for, shown before the person accepts. An unknown, used, revoked or expired link answers one
    # code, and so does a link for another account's address: the page says to sign in with the invited address.
    def preview(account : Int64, token : String) : String
      row = open(@db, account, token)
      {organization: row[2], role: row[3], expires_at: row[4].to_rfc3339}.to_json
    end

    # Makes the signed-in account a member with the invited role, once. An account that is already a member keeps the
    # higher of its role and the invited one.
    def accept(account : Int64, token : String) : String
      @db.transaction do |tx|
        c = tx.connection
        id, organization, name, role, _expires = open(c, account, token, lock: true)
        c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", organization, as: UUID)
        current = c.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", organization, account, as: String)
        granted = current && PostgresManagement::ROLE_RANK[current] >= PostgresManagement::ROLE_RANK[role] ? current : role
        c.exec("INSERT INTO organization_memberships(organization_id,account_id,role,role_locked) VALUES($1,$2,$3,true) ON CONFLICT(organization_id,account_id) DO UPDATE SET role=EXCLUDED.role,role_locked=true", organization, account, granted)
        c.exec("UPDATE organization_invitations SET accepted_at=now() WHERE id=$1", id)
        Records::ControlAudit.insert(c).values(organization_id: organization.to_s, actor: "account:#{account}", action: "access.accept:#{id}:#{granted}", outcome: "success").commit
        {organization_id: organization.to_s, organization: name, role: granted}.to_json
      end.not_nil!
    end

    private def open(db, account : Int64, token : String, lock : Bool = false) : {UUID, UUID, String, String, Time}
      raise ApiFailure.new(404, "invitation_not_found") unless (20..128).includes?(token.bytesize)
      row = db.query_one?("SELECT i.id,i.organization_id,o.name,i.role,i.expires_at,i.email FROM organization_invitations i JOIN organizations o ON o.id=i.organization_id WHERE i.token_hash=$1 AND i.accepted_at IS NULL AND i.revoked_at IS NULL AND i.expires_at > now()#{lock ? " FOR UPDATE OF i" : ""}",
        Invitations.digest(token), as: {UUID, UUID, String, String, Time, String}) || raise ApiFailure.new(404, "invitation_not_found")
      owner = db.query_one?("SELECT 1 FROM accounts WHERE id=$1 AND lower(email)=$2 AND active AND email_verified", account, row[5], as: Int32)
      raise ApiFailure.new(403, "invitation_for_another_account") unless owner
      {row[0], row[1], row[2], row[3], row[4]}
    end
  end
end
