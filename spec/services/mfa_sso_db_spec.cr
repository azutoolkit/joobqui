require "../../src/joobqui"
require "../../src/cli"
require "../api/support"

private alias Api = JoobQUI::Api
private alias Mfa = JoobQUI::Api::Mfa

# The second factor and single sign-on against PostgreSQL: the statements that must happen once, the policies the account
# system adds to a password sign-in, and the columns the migrations make.
describe "second factors and single sign-on, in the database" do
  service = JoobQUI::AccountService.new
  tag = 0

  clear = -> { JOOBQ_DB.exec_query { |connection| connection.exec("DELETE FROM accounts") } }
  make = ->(name : String, role : Api::Role) { service.create("#{name}-#{tag}@example.com", "#{name}#{tag}", "Passw0rd!adm1", role) }
  box = Api::Notifications::SecretBox.new("a key for the specs")
  store = JoobQUI::PgMfaStore.new

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate!
    clear.call
    tag = Random.rand(1_000_000)
  end

  after_each do
    clear.call
    JoobQUI.session.release
  end

  describe "the migrations" do
    it "add the columns, the recovery table and the unique pair, and the table definition agrees" do
      columns = [] of String
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT column_name FROM information_schema.columns WHERE table_name = 'accounts'") { |rs| columns << rs.read(String) }
      end
      %w[oidc_issuer oidc_subject mfa_secret mfa_enabled mfa_last_step].each { |name| columns.should contain(name) }

      indexes = [] of String
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT indexname FROM pg_indexes WHERE tablename IN ('accounts', 'mfa_recovery_codes')") { |rs| indexes << rs.read(String) }
      end
      indexes.should contain("accounts_oidc_identity")
      indexes.should contain("mfa_recovery_codes_account_hash")
    end
  end

  describe JoobQUI::PgMfaStore do
    it "starts with nothing, keeps the secret being enrolled, and refuses it once the factor is on" do
      id = make.call("ada", Api::Role::Operator).id.not_nil!
      store.state(id).should eq(Mfa::State.new(false, nil, nil))

      store.start_setup(id, "sealed-one").should be_true
      store.start_setup(id, "sealed-two").should be_true # asking again replaces it
      store.state(id).not_nil!.secret.should eq("sealed-two")

      store.enable(id, "sealed-one", 5_i64, ["h1"]).should be_false # not the secret being enrolled
      store.enable(id, "sealed-two", 5_i64, ["h1", "h2", "h3"]).should be_true
      store.enable(id, "sealed-two", 6_i64, ["x"]).should be_false # already on
      store.start_setup(id, "sealed-three").should be_false
      store.state(id).should eq(Mfa::State.new(true, "sealed-two", 5_i64))
      store.recovery_hashes(id).should eq(%w[h1 h2 h3])
      store.start_setup(0_i64, "x").should be_false
    end

    it "takes a TOTP step once, and only forwards" do
      id = make.call("ada", Api::Role::Operator).id.not_nil!
      store.start_setup(id, "s")
      store.claim_step(id, 10_i64).should be_false # not on yet
      store.enable(id, "s", 10_i64, ["h"])

      store.claim_step(id, 10_i64).should be_false
      store.claim_step(id, 9_i64).should be_false
      store.claim_step(id, 11_i64).should be_true
      store.claim_step(id, 11_i64).should be_false
    end

    it "lets exactly one of several racing requests take a step, and exactly one use a recovery code" do
      id = make.call("ada", Api::Role::Operator).id.not_nil!
      store.start_setup(id, "s")
      store.enable(id, "s", 1_i64, ["a", "b"])

      steps = ::Channel(Bool).new(8)
      8.times { spawn { steps.send(store.claim_step(id, 50_i64)) } }
      Array.new(8) { steps.receive }.count(&.itself).should eq(1)

      codes = ::Channel(Bool).new(8)
      8.times { spawn { codes.send(store.consume_recovery(id, "a")) } }
      Array.new(8) { codes.receive }.count(&.itself).should eq(1)
      store.recovery_hashes(id).should eq(["b"])
      store.consume_recovery(id, "a").should be_false
      store.consume_recovery(id, "unknown").should be_false
    end

    it "swaps the recovery codes only while the factor is on, and removes everything on disable" do
      id = make.call("ada", Api::Role::Operator).id.not_nil!
      store.replace_recovery(id, ["x"]).should be_false

      store.start_setup(id, "s")
      store.enable(id, "s", 1_i64, ["a", "b"])
      store.consume_recovery(id, "a")
      store.replace_recovery(id, ["c", "d", "e"]).should be_true
      store.recovery_hashes(id).should eq(%w[c d e])

      store.disable(id).should be_true
      store.state(id).should eq(Mfa::State.new(false, nil, nil))
      store.recovery_hashes(id).should be_empty
      JOOBQ_DB.exec_query { |db| db.scalar("SELECT COUNT(*) FROM mfa_recovery_codes WHERE account_id = $1", id).as(Int64) }.should eq(0)
      store.disable(0_i64).should be_false
    end

    it "seals the secret in the column, and keeps the recovery codes as hashes the service cannot be fooled by" do
      id = make.call("ada", Api::Role::Admin).id.not_nil!
      redis = -> { ApiSpec.store.redis }
      mfa = Mfa::Service.new(store, box, redis, required: -> { [] of Api::Role })

      setup = mfa.setup(id, "ada@example.com")
      raw = JOOBQ_DB.exec_query { |db| db.scalar("SELECT mfa_secret FROM accounts WHERE id = $1", id).as(String) }
      raw.should_not contain(setup.secret)
      box.open(raw, "mfa:#{id}").should eq(setup.secret)

      key = Mfa::Base32.decode(setup.secret).not_nil!
      codes = mfa.enable(id, Mfa::Totp.code(key, Mfa::Totp.step(Time.utc)))
      hashes = JOOBQ_DB.exec_query do |db|
        found = [] of String
        db.query_each("SELECT code_hash FROM mfa_recovery_codes WHERE account_id = $1", id) { |rs| found << rs.read(String) }
        found
      end
      hashes.size.should eq(10)
      hashes.join.should_not contain(codes.first.delete('-'))
      hashes.each { |hash| hash.should match(/\A[0-9a-f]{64}\z/) }

      mfa.verify(id, codes[0]).how.should eq("recovery")
      expect_raises(Mfa::WrongCode) { mfa.verify(id, codes[0]) }
      mfa.status(id, Api::Role::Admin).recovery_codes.should eq(9)
    end
  end

  describe JoobQUI::AccountCredentials do
    it "signs in as before when no second factor is asked for" do
      account = make.call("ada", Api::Role::Operator)
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role })
      session = JoobQUI.session.create

      step = credentials.begin_sign_in(account.email, "Passw0rd!adm1")

      step.should be_a(Api::SignedIn)
      step.as(Api::SignedIn).enrolling.should be_false
      session.user_id.should eq(account.id)
      session.mfa_enrolling.should be_false
      credentials.begin_sign_in(account.email, "wrong").should be_nil
    end

    it "gives no session to an account with a second factor, until the code is right" do
      account = make.call("ada", Api::Role::Operator)
      id = account.id.not_nil!
      store.start_setup(id, "s")
      store.enable(id, "s", 1_i64, ["h"])
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role })
      session = JoobQUI.session.create

      step = credentials.begin_sign_in(account.email, "Passw0rd!adm1")

      step.should eq(Api::MfaNeeded.new(id, account.email))
      session.authenticated?.should be_false

      credentials.finish_mfa_sign_in(id).should eq(Api::SignedIn.new(account.email, Api::Role::Operator))
      session.user_id.should eq(id)
      session.mfa_enrolling.should be_false
    end

    it "limits a session to enrolling when the role must have a factor and the account has none, and lifts it once enrolled" do
      admin = make.call("root", Api::Role::Admin)
      operator = make.call("ops", Api::Role::Operator)
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [Api::Role::Admin] })

      session = JoobQUI.session.create
      first = credentials.begin_sign_in(admin.email, "Passw0rd!adm1").as(Api::SignedIn)
      first.enrolling.should be_true
      session.mfa_enrolling.should be_true
      JoobQUI.signed_in_principal.not_nil!.enrolling.should be_true

      credentials.mfa_enrolled(HTTP::Server::Context.new(HTTP::Request.new("POST", "/"), HTTP::Server::Response.new(IO::Memory.new)))
      session.mfa_enrolling.should be_false
      JoobQUI.signed_in_principal.not_nil!.enrolling.should be_false

      JoobQUI.session.release
      session = JoobQUI.session.create
      credentials.begin_sign_in(operator.email, "Passw0rd!adm1").as(Api::SignedIn).enrolling.should be_false
      session.mfa_enrolling.should be_false
    end

    it "keeps the limit in the session cookie, and lifts it for the next request once the factor is enrolled" do
      admin = make.call("root", Api::Role::Admin)
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [Api::Role::Admin] })
      serve = ->(cookies : HTTP::Cookies?, body : HTTP::Server::Context -> Nil) do
        request = HTTP::Request.new("GET", "/")
        cookies.try(&.add_request_headers(request.headers))
        context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
        handler = JoobQUI::Handlers::SessionManager.new(JoobQUI.session)
        handler.next = ->(c : HTTP::Server::Context) { body.call(c) }
        handler.call(context)
        jar = HTTP::Cookies.new
        context.response.cookies.each { |cookie| jar << HTTP::Cookie.new(cookie.name, cookie.value) }
        jar
      end
      principal = nil.as(Api::Principal?)

      browser = serve.call(nil, ->(_c : HTTP::Server::Context) { credentials.begin_sign_in(admin.email, "Passw0rd!adm1"); nil })
      serve.call(browser, ->(_c : HTTP::Server::Context) { principal = JoobQUI.signed_in_principal; nil })
      principal.not_nil!.enrolling.should be_true

      done = serve.call(browser, ->(c : HTTP::Server::Context) { credentials.mfa_enrolled(c); nil })
      next_request = serve.call(done, ->(_c : HTTP::Server::Context) { principal = JoobQUI.signed_in_principal; nil })
      principal.not_nil!.enrolling.should be_false
      principal.not_nil!.account_id.should eq(admin.id)
      next_request.should be_empty # nothing changed, so no cookies were rewritten
    end

    it "does not let a session whose factor is required reach JoobQ's own routes" do
      admin = make.call("root", Api::Role::Admin)
      JoobQUI::AccountCredentials.new(store, false, -> { [Api::Role::Admin] }).begin_sign_in(admin.email, "Passw0rd!adm1")
      reached = false
      guard = JoobQUI::Handlers::JoobQGuard.new
      guard.next = ->(_context : HTTP::Server::Context) { reached = true }
      io = IO::Memory.new
      context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/joobq/queues"), HTTP::Server::Response.new(io))

      guard.call(context)
      context.response.close

      reached.should be_false
      context.response.status_code.should eq(403)
      io.to_s.should contain("mfa_enrolment_required")

      health = HTTP::Server::Context.new(HTTP::Request.new("GET", "/joobq/health/check"), HTTP::Server::Response.new(IO::Memory.new))
      guard.call(health)
      reached.should be_true # the health check is not behind it
    end

    it "closes password sign-in to everyone but admins when single sign-on is the only way, with the answer a wrong password gets" do
      admin = make.call("root", Api::Role::Admin)
      viewer = make.call("view", Api::Role::Viewer)
      credentials = JoobQUI::AccountCredentials.new(store, true, -> { [] of Api::Role })
      JoobQUI.session.create

      credentials.begin_sign_in(viewer.email, "Passw0rd!adm1").should be_nil # the right password: nothing says so
      credentials.begin_sign_in(viewer.email, "wrong").should be_nil
      JoobQUI.session.current_session.authenticated?.should be_false
      id = viewer.id.not_nil!
      credentials.finish_mfa_sign_in(id).should be_nil

      credentials.begin_sign_in(admin.email, "Passw0rd!adm1").should be_a(Api::SignedIn)
    end

    it "signs in a person the provider vouched for, with the role they have, and refuses an inactive account" do
      account = make.call("sso", Api::Role::Operator)
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role })
      person = Api::Sso::Person.new(account.id.not_nil!, account.email, account.username, Api::Role::Operator, true, "sub", "https://idp")
      session = JoobQUI.session.create

      credentials.sign_in_sso(person).should eq(Api::SignedIn.new(account.email, Api::Role::Operator))
      session.user_id.should eq(account.id)
      session.role.should eq("operator")
      session.mfa_enrolling.should be_false # the provider is responsible for the second factor

      JOOBQ_DB.exec_query { |db| db.exec("UPDATE accounts SET active = FALSE WHERE id = $1", account.id) }
      expect_raises(Api::Forbidden) { credentials.sign_in_sso(person) }
    end

    it "gives a new session id at every kind of sign-in, so one planted before it never becomes the signed-in one" do
      account = make.call("ada", Api::Role::Operator)
      id = account.id.not_nil!
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role })
      person = Api::Sso::Person.new(id, account.email, account.username, Api::Role::Operator, true, "sub", "https://idp")
      seen = [] of String
      sign_ins = [
        -> { credentials.begin_sign_in(account.email, "Passw0rd!adm1"); nil },
        -> { credentials.finish_mfa_sign_in(id); nil },
        -> { credentials.sign_in_sso(person); nil },
      ]

      sign_ins.each do |sign_in|
        session = JoobQUI.session.create
        before = session.session_id
        sign_in.call
        JoobQUI.session.current_session.authenticated?.should be_true
        JoobQUI.session.current_session.session_id.should_not eq(before)
        seen << before << JoobQUI.session.current_session.session_id
        JoobQUI.session.release
      end
      seen.uniq.size.should eq(6)
    end

    it "starts a single sign-on session after the instant its account's sessions were ended" do
      account = make.call("sso", Api::Role::Operator)
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role })
      person = Api::Sso::Person.new(account.id.not_nil!, account.email, account.username, Api::Role::Operator, true, "sub", "https://idp")
      session = JoobQUI.session.create
      later = Time.utc.to_unix_ms + 60_000

      credentials.sign_in_sso(person, later)

      session.signed_in_at.should eq(later + 1)
      JoobQUI.session.create
      credentials.sign_in_sso(person)
      JoobQUI.session.current_session.signed_in_at.should be < later # no instant given: the time of the sign-in
    end

    it "limits a single sign-on session to enrolling when its role must have a factor, unless that is exempted or it has one" do
      admin = make.call("root", Api::Role::Admin)
      id = admin.id.not_nil!
      person = Api::Sso::Person.new(id, admin.email, admin.username, Api::Role::Admin, true, "sub", "https://idp")
      required = -> { [Api::Role::Admin] }

      JoobQUI.session.create
      JoobQUI::AccountCredentials.new(store, false, required).sign_in_sso(person).enrolling.should be_true
      JoobQUI.session.current_session.mfa_enrolling.should be_true

      JoobQUI.session.create
      JoobQUI::AccountCredentials.new(store, false, required, sso_exempt: true).sign_in_sso(person).enrolling.should be_false
      JoobQUI.session.current_session.mfa_enrolling.should be_false

      JoobQUI.session.create
      JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role }).sign_in_sso(person).enrolling.should be_false

      store.start_setup(id, "s")
      store.enable(id, "s", 1_i64, ["h"])
      JoobQUI.session.create
      JoobQUI::AccountCredentials.new(store, false, required).sign_in_sso(person).enrolling.should be_false # it has a factor
    end

    it "checks a password for the routes that ask again" do
      account = make.call("ada", Api::Role::Operator)
      credentials = JoobQUI::AccountCredentials.new(store, false, -> { [] of Api::Role })

      credentials.password_matches?(account.id.not_nil!, "Passw0rd!adm1").should be_true
      credentials.password_matches?(account.id.not_nil!, "nope").should be_false
      credentials.password_matches?(0_i64, "Passw0rd!adm1").should be_false
    end
  end

  describe JoobQUI::MfaGate do
    it "says an account owes a second factor when its role requires one and it has none, and remembers for a short while" do
      admin = make.call("root", Api::Role::Admin).id.not_nil!
      operator = make.call("ops", Api::Role::Operator).id.not_nil!
      JoobQUI::MfaGate.clear

      JoobQUI::MfaGate.owes?(admin, [Api::Role::Admin]).should be_true
      JoobQUI::MfaGate.owes?(operator, [Api::Role::Admin]).should be_false
      JoobQUI::MfaGate.owes?(0_i64, [Api::Role::Admin]).should be_false
      JoobQUI::MfaGate.owes?(admin, [] of Api::Role).should be_false

      store.start_setup(admin, "s")
      store.enable(admin, "s", 1_i64, ["h"])
      JoobQUI::MfaGate.owes?(admin, [Api::Role::Admin]).should be_true # still the remembered answer
      JoobQUI::MfaGate.forget(admin)
      JoobQUI::MfaGate.owes?(admin, [Api::Role::Admin]).should be_false
    end
  end

  describe JoobQUI::SsoAccounts do
    accounts = JoobQUI::SsoAccounts.new

    it "makes an active account with a password nobody knows, tied to the subject, and finds it again" do
      person = accounts.create("New.Person@Corp.example", "new_person", Api::Role::Operator, "https://idp", "sub-1")

      person.role.should eq(Api::Role::Operator)
      person.active.should be_true
      accounts.by_subject("https://idp", "sub-1").should eq(person)
      accounts.by_subject("https://other", "sub-1").should be_nil
      accounts.by_email("new.person@corp.example").should eq(person)
      record = JoobQUI::AccountRecord.find!(person.id)
      record.email_verified.should be_true
      ["", "password", "Passw0rd!", "Aa1!"].each { |guess| record.authenticate(guess).should be_false }
    end

    it "refuses a second account for the same email" do
      accounts.create("dup@corp.example", "dup_one", Api::Role::Viewer, "https://idp", "sub-1")

      expect_raises(Api::Sso::Accounts::EmailTaken) { accounts.create("dup@corp.example", "dup_two", Api::Role::Viewer, "https://idp", "sub-2") }
    end

    it "leaves no account behind when its subject cannot be tied to it" do
      accounts.create("first@corp.example", "first_one", Api::Role::Viewer, "https://idp", "sub-1")

      expect_raises(Api::Sso::Accounts::EmailTaken) { accounts.create("second@corp.example", "second_one", Api::Role::Viewer, "https://idp", "sub-1") }

      JoobQUI::AccountRecord.find_by(email: "second@corp.example").should be_nil
      accounts.by_subject("https://idp", "sub-1").not_nil!.email.should eq("first@corp.example")
    end

    it "links a subject only to an account that has none, and one subject to one account" do
      first = make.call("first", Api::Role::Viewer).id.not_nil!
      second = make.call("second", Api::Role::Viewer).id.not_nil!

      accounts.link(first, "https://idp", "sub-1").should be_true
      accounts.link(first, "https://idp", "sub-2").should be_false   # already someone's
      accounts.link(second, "https://idp", "sub-1").should be_false  # the pair is unique
      accounts.link(second, "https://other", "sub-1").should be_true # another provider's subject is another person
      accounts.by_subject("https://idp", "sub-1").not_nil!.id.should eq(first)
    end

    it "changes a role like an admin does: the sessions end, and the last admin stays" do
      admin = make.call("root", Api::Role::Admin).id.not_nil!
      other = make.call("ops", Api::Role::Operator).id.not_nil!

      expect_raises(Api::Directory::LastAdmin) { accounts.change_role(admin, Api::Role::Viewer) }
      accounts.change_role(other, Api::Role::Viewer)

      JoobQUI::AccountRecord.find!(other).role.should eq("viewer")
      ApiSpec.store.redis.exists("joobqui:sessions-ended:#{other}").should eq(1)
    end
  end

  describe "the command line" do
    it "removes an account's second factor, ends its sessions, and records both the intent and the result" do
      account = make.call("lost", Api::Role::Admin)
      id = account.id.not_nil!
      store.start_setup(id, "s")
      store.enable(id, "s", 1_i64, ["a"])
      stdout, stderr = IO::Memory.new, IO::Memory.new

      JoobQUI::Cli.run(["accounts:mfa:reset", account.email.upcase], stdout, stderr).should eq(0)

      stdout.to_s.should contain("off for #{account.email}")
      store.state(id).not_nil!.enabled.should be_false
      ApiSpec.store.redis.exists("joobqui:sessions-ended:#{id}").should eq(1)
      rows = JoobQUI::AuditStore.new.search(Api::AuditFilter.new(action: "mfa.reset"), 0, 10).reverse
      rows.map(&.outcome).should eq(["pending", "success"])
      rows.map(&.actor).uniq.first.should start_with("cli:")
    end

    it "says so for an account that is not there, and for a missing email" do
      stdout, stderr = IO::Memory.new, IO::Memory.new

      JoobQUI::Cli.run(["accounts:mfa:reset", "nobody@example.com"], stdout, stderr).should eq(1)
      stderr.to_s.should contain("No account")
      JoobQUI::Cli.run(["accounts:mfa:reset"], stdout, IO::Memory.new).should eq(1)
    end
  end
end
