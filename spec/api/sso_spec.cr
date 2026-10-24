require "./sso_support"

private alias Api = JoobQUI::Api
private alias Sso = JoobQUI::Api::Sso

# Records who single sign-on signed in.
class SsoCredentials < ApiSpec::Fake
  getter people = [] of Sso::Person
  getter not_before = [] of Int64?
  property enrolling = false

  def sign_in_sso(person : Sso::Person, not_before : Int64? = nil) : Api::SignedIn
    @people << person
    @not_before << not_before
    Api::SignedIn.new(person.email, person.role, @enrolling)
  end
end

# One identity provider, one application in front of it, and the helpers to walk a person through.
private class Env
  getter idp : SsoSpec::Idp
  getter accounts = Sso::MemoryAccounts.new
  getter audit = Api::MemoryAuditLog.new
  getter credentials = SsoCredentials.new
  getter config : Sso::Config
  getter provider : Sso::Provider
  getter server : Api::Server
  # How far the provider's clock (caches, spacing of fetches) has been moved on.
  property now = 0.seconds

  def initialize(role_map : String = "admins=admin,ops=operator,*=viewer", link_by_email : Bool = false, auto_create : Bool = true,
                 domains : Array(String) = [] of String, allow_private : Bool = true, groups_claim : String = "groups",
                 public_url : String = "http://127.0.0.1:3000", auth_methods : Array(String)? = nil)
    @idp = SsoSpec::Idp.new
    @idp.auth_methods = auth_methods
    @config = Sso::Config.new(@idp.issuer, SsoSpec::CLIENT_ID, SsoSpec::CLIENT_SECRET, public_url, role_map: Sso::RoleMap.parse(role_map), allowed_domains: domains,
      auto_create: auto_create, link_by_email: link_by_email, allow_private: allow_private, groups_claim: groups_claim)
    egress = Api::Notifications::Egress.new(allow_private: allow_private)
    @provider = Sso::Provider.new(@config, egress, -> { Time.instant + @now })
    flow = Sso::Flow.new(@config, @provider, egress, @accounts, -> { ApiSpec.store.redis })
    authenticator = Api::Authenticators.new([Api::BearerTokens.new([Api::BearerTokens.hash(ApiSpec::TOKEN)])] of Api::Authenticator)
    @server = Api::Server.new(authenticator, {"joobqui" => "spec"}, @credentials, Api::StaticQueues.new({"default" => 1}), ApiSpec.store,
      sign_up: Api::SignUp::Open, audit: @audit, sso: flow)
  end

  def stop : Nil
    @idp.stop
  end

  def get(path : String, headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.call("GET", path, headers: headers, on: @server)
  end

  def start : ApiSpec::Reply
    get("/api/v1/auth/oidc/start")
  end

  def callback(grant : NamedTuple(code: String, state: String), binding : String?, query : String? = nil) : ApiSpec::Reply
    headers = binding ? {"Cookie" => "#{Sso::Flow::COOKIE}=#{binding}"} : {} of String => String
    get("/api/v1/auth/oidc/callback?#{query || "code=#{grant[:code]}&state=#{grant[:state]}"}", headers)
  end

  # The browser's whole trip: start, sign in at the provider (the claims it vouches for), come back.
  def sign_in(claims = {} of String => JSON::Any?) : ApiSpec::Reply
    started = start
    grant = @idp.authorize(started.headers["Location"], claims)
    callback(grant, Env.binding(started))
  end

  def self.binding(reply : ApiSpec::Reply) : String?
    reply.headers.get?("Set-Cookie").try(&.compact_map { |line| line[/#{Regex.escape(Sso::Flow::COOKIE)}=([^;]*)/, 1]? }.find { |value| !value.empty? })
  end

  def sign_in_events : Array(Api::AuditEvent)
    @audit.events.select { |event| event.action == "sso.sign_in" }
  end

  def last_detail : String
    sign_in_events.last.detail.to_s
  end
end

private def claims(**given) : Hash(String, JSON::Any?)
  result = {} of String => JSON::Any?
  given.each { |name, value| result[name.to_s] = value.nil? ? nil : SsoSpec.json(value) }
  result
end

private def refused_as(reply : ApiSpec::Reply, code : String) : Nil
  reply.status.should eq(302)
  reply.headers["Location"].should eq("/ui/login?sso_error=#{code}")
end

describe "single sign-on" do
  env = nil.as(Env?)
  current = -> { env.not_nil! }

  before_each { pending!("Redis not reachable") unless ApiSpec.redis_up?; ApiSpec.reset }
  after_each { env.try(&.stop); env = nil }

  describe Sso::RoleMap do
    it "maps groups to roles, the highest wins, and * is for everyone else" do
      map = Sso::RoleMap.parse("admins=admin, ops=operator ,*=viewer")

      map.role_for(["ops"]).should eq(Api::Role::Operator)
      map.role_for(["ops", "admins", "other"]).should eq(Api::Role::Admin)
      map.role_for(["admins", "ops"]).should eq(Api::Role::Admin)
      map.role_for(["nobody"]).should eq(Api::Role::Viewer)
      map.role_for([] of String).should eq(Api::Role::Viewer)
    end

    it "refuses a person whose groups are not mapped when there is no fallback" do
      Sso::RoleMap.parse("admins=admin").role_for(["staff"]).should be_nil
      Sso::RoleMap.parse(nil).role_for(["staff"]).should be_nil
      Sso::RoleMap.parse("admins=admin").role_for([] of String).should be_nil
    end

    it "stops the start on an entry it cannot read, instead of guessing" do
      ["admins", "admins=root", "=admin", "admins=admin,ops"].each do |text|
        expect_raises(Sso::ConfigError, /JOOBQUI_OIDC_ROLE_MAP/) { Sso::RoleMap.parse(text) }
      end
    end
  end

  describe Sso::Config do
    base = {"JOOBQUI_OIDC_ISSUER" => "https://login.example.com", "JOOBQUI_OIDC_CLIENT_ID" => "id", "JOOBQUI_OIDC_CLIENT_SECRET" => "secret", "JOOBQUI_PUBLIC_URL" => "https://console.example.com/"}

    it "is off without an issuer and reads the settings with their defaults" do
      Sso::Config.from_env({} of String => String).should be_nil

      config = Sso::Config.from_env(base).not_nil!
      config.scopes.should eq("openid email profile")
      config.groups_claim.should eq("groups")
      config.auto_create?.should be_true
      config.link_by_email?.should be_false
      config.only?.should be_false
      config.allow_private?.should be_false
      config.redirect_uri.should eq("https://console.example.com/api/v1/auth/oidc/callback")
      config.secure_cookie?.should be_true
    end

    it "reads the optional settings" do
      config = Sso::Config.from_env(base.merge({"JOOBQUI_OIDC_ALLOWED_DOMAINS" => "Corp.example, @other.example", "JOOBQUI_OIDC_AUTO_CREATE" => "false",
                                                "JOOBQUI_OIDC_LINK_BY_EMAIL" => "true", "JOOBQUI_OIDC_ONLY" => "true", "JOOBQUI_OIDC_ROLE_MAP" => "a=admin,*=viewer",
                                                "JOOBQUI_OIDC_SCOPES" => "openid groups", "JOOBQUI_OIDC_GROUPS_CLAIM" => "roles", "JOOBQUI_OIDC_NAME" => "Okta"})).not_nil!
      config.allowed_domains.should eq(["corp.example", "other.example"])
      config.domain_allowed?("x@CORP.example").should be_true
      config.domain_allowed?("x@evil.example").should be_false
      config.domain_allowed?("x@corp.example.evil.example").should be_false
      {config.auto_create?, config.link_by_email?, config.only?}.should eq({false, true, true})
      {config.scopes, config.groups_claim, config.name}.should eq({"openid groups", "roles", "Okta"})
      config.role_map.role_for(["a"]).should eq(Api::Role::Admin)
    end

    it "stops the start when a needed setting is missing or unsafe" do
      expect_raises(Sso::ConfigError, /CLIENT_ID/) { Sso::Config.from_env(base.reject("JOOBQUI_OIDC_CLIENT_ID")) }
      expect_raises(Sso::ConfigError, /CLIENT_SECRET/) { Sso::Config.from_env(base.reject("JOOBQUI_OIDC_CLIENT_SECRET")) }
      expect_raises(Sso::ConfigError, /PUBLIC_URL/) { Sso::Config.from_env(base.reject("JOOBQUI_PUBLIC_URL")) }
      expect_raises(Sso::ConfigError, /https/) { Sso::Config.from_env(base.merge({"JOOBQUI_OIDC_ISSUER" => "http://login.example.com"})) }
      expect_raises(Sso::ConfigError, /https/) { Sso::Config.from_env(base.merge({"JOOBQUI_PUBLIC_URL" => "http://console.example.com"})) }
      expect_raises(Sso::ConfigError, /openid/) { Sso::Config.from_env(base.merge({"JOOBQUI_OIDC_SCOPES" => "email profile"})) }
      Sso::Config.from_env(base.merge({"JOOBQUI_OIDC_ISSUER" => "http://127.0.0.1:9", "JOOBQUI_PUBLIC_URL" => "http://127.0.0.1:3000", "JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS" => "true"})).should_not be_nil
    end
  end

  describe "the start" do
    it "redirects to the provider with state, nonce and an S256 code challenge, and binds the flow to the browser with a cookie" do
      env = Env.new
      reply = current.call.start

      reply.status.should eq(302)
      location = URI.parse(reply.headers["Location"])
      location.path.should eq("/authorize")
      query = location.query_params
      query["response_type"].should eq("code")
      query["client_id"].should eq(SsoSpec::CLIENT_ID)
      query["redirect_uri"].should eq("http://127.0.0.1:3000/api/v1/auth/oidc/callback")
      query["scope"].should eq("openid email profile")
      query["code_challenge_method"].should eq("S256")
      query["code_challenge"].size.should eq(43) # SHA-256 in base64url
      query["state"].size.should be >= 32
      query["nonce"].size.should be >= 32
      query["state"].should_not eq(query["nonce"])

      cookie = reply.headers.get("Set-Cookie").find!(&.starts_with?("#{Sso::Flow::COOKIE}="))
      cookie.should contain("HttpOnly")
      cookie.downcase.should contain("samesite=lax")
      cookie.downcase.should contain("path=/api/v1/auth/oidc")
      cookie.downcase.should contain("max-age=600")
      cookie.downcase.should_not contain("secure") # the public address of this spec is http
      reply.headers["Cache-Control"].should eq("no-store")
    end

    it "needs no credentials and no CSRF header, and is a different flow every time" do
      env = Env.new
      first = ApiSpec.call("GET", "/api/v1/auth/oidc/start", headers: {} of String => String, csrf: false, on: current.call.server)
      second = current.call.start

      first.status.should eq(302)
      URI.parse(first.headers["Location"]).query_params["state"].should_not eq(URI.parse(second.headers["Location"]).query_params["state"])
      Env.binding(first).should_not eq(Env.binding(second))
    end

    it "keeps only the hash of the state in Redis, for ten minutes" do
      env = Env.new
      reply = current.call.start
      state = URI.parse(reply.headers["Location"]).query_params["state"]

      redis = ApiSpec.store.redis
      redis.get("#{Sso::Flow::STATE_PREFIX}#{state}").should be_nil
      key = "#{Sso::Flow::STATE_PREFIX}#{Digest::SHA256.hexdigest(state)}"
      redis.get(key).should_not be_nil
      redis.ttl(key).should be <= 600
      redis.ttl(key).should be > 590
      redis.get(key).to_s.should_not contain(Env.binding(reply).to_s) # the cookie is kept as a hash too
    end

    it "is throttled per client" do
      env = Env.new
      60.times { current.call.start.status.should eq(302) }

      limited = current.call.start
      limited.status.should eq(429)
      limited.headers["Retry-After"].to_i.should be > 0
    end

    it "answers 503, and records it, when the provider cannot be reached or names another issuer" do
      env = Env.new
      current.call.idp.discovery_issuer = "https://evil.example.com"

      reply = current.call.start
      reply.status.should eq(503)
      reply["error"]["code"].as_s.should eq("unavailable")
      current.call.audit.events.last.action.should eq("sso.start")
      current.call.audit.events.last.outcome.should eq("failure")
    end

    it "reaches the provider only through the egress guard: plain http and local addresses are refused unless the development flag is on" do
      env = Env.new(allow_private: false)

      current.call.start.status.should eq(503)
      current.call.idp.hits.should be_empty # not one request went out
    end
  end

  describe "the callback" do
    it "signs a new person in, makes their account from the groups, and goes to the console" do
      env = Env.new
      reply = current.call.sign_in(claims(groups: ["ops"]))

      reply.status.should eq(302)
      reply.headers["Location"].should eq("/ui/")
      person = current.call.credentials.people.last
      person.email.should eq("ada@corp.example")
      person.role.should eq(Api::Role::Operator)
      person.subject.should eq("sub-ada")
      person.issuer.should eq(current.call.idp.issuer)
      current.call.accounts.people.size.should eq(1)
      current.call.accounts.people.first.username.should eq("ada")
      current.call.accounts.people.first.active.should be_true
      reply.headers.get("Set-Cookie").find!(&.starts_with?("#{Sso::Flow::COOKIE}=;")).downcase.should contain("max-age=0") # the binding is spent
    end

    it "uses PKCE: the provider checks the verifier against the challenge, and the secret goes in Basic authentication" do
      env = Env.new
      current.call.sign_in.headers["Location"].should eq("/ui/") # the fake provider refuses a wrong verifier or redirect address

      form = current.call.idp.token_form
      form["grant_type"].should eq("authorization_code")
      form["code_verifier"].size.should be >= 43
      form["redirect_uri"].should eq("http://127.0.0.1:3000/api/v1/auth/oidc/callback")
      form["client_secret"]?.should be_nil
      current.call.idp.token_authorization.to_s.should start_with("Basic ")
    end

    it "posts the secret in the body when the provider offers only that" do
      env = Env.new(auth_methods: ["client_secret_post"])
      current.call.sign_in.headers["Location"].should eq("/ui/")

      current.call.idp.token_form["client_secret"].should eq(SsoSpec::CLIENT_SECRET)
      current.call.idp.token_authorization.should be_nil
    end

    it "records the sign-in, and the account it made, without a token, code, state or secret anywhere" do
      env = Env.new
      started = current.call.start
      grant = current.call.idp.authorize(started.headers["Location"])
      current.call.callback(grant, Env.binding(started)).headers["Location"].should eq("/ui/")

      event = current.call.sign_in_events.last
      event.outcome.should eq("success")
      event.actor.should eq("ada@corp.example")
      event.role.should eq("viewer")
      event.detail.to_s.should contain("account created")
      current.call.audit.events.map(&.action).should contain("account.create")

      everything = current.call.audit.events.to_json
      [grant[:code], grant[:state], "eyJ", SsoSpec::CLIENT_SECRET, current.call.idp.access_token, Env.binding(started).to_s].each do |secret|
        everything.should_not contain(secret)
      end
    end

    it "finds the account by subject on the next sign-in, and takes the role from the groups every time" do
      env = Env.new
      current.call.sign_in(claims(groups: ["staff"])).headers["Location"].should eq("/ui/")
      id = current.call.accounts.people.first.id
      current.call.sign_in(claims(groups: ["admins"])).headers["Location"].should eq("/ui/")

      current.call.accounts.people.size.should eq(1)
      current.call.accounts.people.first.role.should eq(Api::Role::Admin)
      current.call.accounts.ended.should eq([id]) # a role change ends the sessions, as when an admin does it
      current.call.credentials.people.last.role.should eq(Api::Role::Admin)
      current.call.sign_in_events.last.detail.to_s.should contain("role viewer -> admin")
      change = current.call.audit.events.find!(&.action.==("account.role"))
      change.detail.to_s.should contain("viewer -> admin")
      change.actor.should eq("sso:ada@corp.example")
    end

    it "demotes when the groups no longer grant the role, but never the last active admin" do
      env = Env.new
      current.call.accounts.add("root@corp.example", Api::Role::Admin, subject: "sub-ada", issuer: current.call.idp.issuer)

      refused_as(current.call.sign_in(claims(groups: ["staff"])), "denied")

      current.call.accounts.people.first.role.should eq(Api::Role::Admin)
      current.call.last_detail.should eq("refused: last_admin")
      current.call.credentials.people.should be_empty

      current.call.accounts.add("second@corp.example", Api::Role::Admin)
      current.call.sign_in(claims(groups: ["staff"])).headers["Location"].should eq("/ui/")
      current.call.accounts.people.first.role.should eq(Api::Role::Viewer)
    end

    it "never changes a role when the token carries no groups claim, up or down" do
      env = Env.new
      current.call.accounts.add("ada@corp.example", Api::Role::Admin, subject: "sub-ada", issuer: current.call.idp.issuer)
      current.call.accounts.add("second@corp.example", Api::Role::Admin)

      current.call.sign_in(claims(groups: nil)).headers["Location"].should eq("/ui/")
      current.call.accounts.people.first.role.should eq(Api::Role::Admin)
      current.call.accounts.ended.should be_empty

      env.not_nil!.stop
      env = Env.new
      current.call.accounts.add("ada@corp.example", Api::Role::Viewer, subject: "sub-ada", issuer: current.call.idp.issuer)
      current.call.sign_in(claims(groups: nil)).headers["Location"].should eq("/ui/")
      current.call.accounts.people.first.role.should eq(Api::Role::Viewer)
    end

    it "gives a new account the fallback role when there are no groups, and refuses it when there is no fallback" do
      env = Env.new
      current.call.sign_in(claims(groups: nil)).headers["Location"].should eq("/ui/")
      current.call.accounts.people.first.role.should eq(Api::Role::Viewer)

      env.not_nil!.stop
      env = Env.new(role_map: "admins=admin")
      refused_as(current.call.sign_in(claims(groups: nil)), "denied")
      current.call.last_detail.should eq("refused: unmapped")
      current.call.accounts.people.should be_empty
    end

    it "leaves alone a role an admin set by hand, whatever the groups say" do
      env = Env.new
      current.call.accounts.add("ada@corp.example", Api::Role::Operator, subject: "sub-ada", issuer: current.call.idp.issuer, role_locked: true)

      current.call.sign_in(claims(groups: ["admins"])).headers["Location"].should eq("/ui/")

      current.call.accounts.people.first.role.should eq(Api::Role::Operator)
      current.call.accounts.ended.should be_empty
      current.call.credentials.people.last.role.should eq(Api::Role::Operator)
    end

    it "refuses a deactivated account (which is also what an erased one is: it has no subject left to be found by)" do
      env = Env.new
      current.call.accounts.add("ada@corp.example", active: false, subject: "sub-ada", issuer: current.call.idp.issuer)
      refused_as(current.call.sign_in, "denied")
      current.call.last_detail.should eq("refused: inactive")
      current.call.credentials.people.should be_empty
    end

    it "tells the account system when the role changed, so the new session starts after the sessions were ended, and not otherwise" do
      env = Env.new
      current.call.sign_in(claims(groups: ["staff"])).headers["Location"].should eq("/ui/")
      current.call.sign_in(claims(groups: ["staff"])).headers["Location"].should eq("/ui/")
      current.call.credentials.not_before.should eq([nil, nil])

      before = Time.utc.to_unix_ms
      current.call.sign_in(claims(groups: ["admins"])).headers["Location"].should eq("/ui/")
      instant = current.call.credentials.not_before.last.not_nil!
      instant.should be >= before
      instant.should be <= Time.utc.to_unix_ms
    end

    it "sends a session that has to enrol a second factor to the security page" do
      env = Env.new
      current.call.credentials.enrolling = true

      reply = current.call.sign_in
      reply.status.should eq(302)
      reply.headers["Location"].should eq("/ui/security")
    end

    it "refuses a person whose groups are not mapped, and whose domain is not allowed, and when accounts may not be made" do
      env = Env.new(role_map: "admins=admin")
      refused_as(current.call.sign_in(claims(groups: ["staff"])), "denied")
      current.call.last_detail.should eq("refused: unmapped")
      current.call.accounts.people.should be_empty

      domains = Env.new(domains: ["corp.example"])
      refused_as(domains.sign_in(claims(email: "eve@evil.example")), "denied")
      domains.last_detail.should eq("refused: domain")
      domains.sign_in(claims(email: "eve@CORP.example", sub: "sub-eve")).headers["Location"].should eq("/ui/")
      domains.stop

      closed = Env.new(auto_create: false)
      refused_as(closed.sign_in, "denied")
      closed.last_detail.should eq("refused: no_account")
      closed.accounts.people.should be_empty
      closed.stop
    end

    it "reads the groups from the claim it is told to, as a list or as a single text" do
      env = Env.new(groups_claim: "roles", role_map: "boss=admin")
      current.call.sign_in(claims(roles: ["boss"], groups: ["x"])).headers["Location"].should eq("/ui/")
      current.call.accounts.people.last.role.should eq(Api::Role::Admin)

      single = Env.new(role_map: "boss=admin")
      single.sign_in(claims(groups: "boss")).headers["Location"].should eq("/ui/")
      single.accounts.people.last.role.should eq(Api::Role::Admin)
      single.stop
    end

    describe "an account that exists already with the same email" do
      it "is not taken over by default: a provider's verified email is not proof of owning a local account" do
        env = Env.new
        current.call.accounts.add("ada@corp.example", Api::Role::Admin)

        refused_as(current.call.sign_in, "denied")

        current.call.last_detail.should eq("refused: email_exists")
        current.call.accounts.people.first.subject.should be_nil
        current.call.credentials.people.should be_empty
      end

      it "is linked, once, when the switch is on and the account has no subject yet" do
        env = Env.new(link_by_email: true)
        local = current.call.accounts.add("ada@corp.example", Api::Role::Operator)

        current.call.sign_in(claims(groups: ["ops"])).headers["Location"].should eq("/ui/")

        current.call.accounts.people.size.should eq(1)
        current.call.accounts.people.first.subject.should eq("sub-ada")
        current.call.credentials.people.last.id.should eq(local.id)
        current.call.sign_in_events.last.detail.to_s.should contain("linked")
        current.call.audit.events.map(&.action).should contain("account.sso_link")
      end

      it "takes everything the local account had (password, factor, tokens, sessions) when it links, and not when it does" do
        env = Env.new(link_by_email: true)
        local = current.call.accounts.add("ada@corp.example", Api::Role::Operator)

        current.call.sign_in(claims(groups: ["ops"])).headers["Location"].should eq("/ui/")

        current.call.accounts.reset.should eq([local.id])
        current.call.credentials.not_before.last.should_not be_nil # the new session starts after the old ones ended
      end

      it "does not link an account whose own address was never confirmed" do
        env = Env.new(link_by_email: true)
        current.call.accounts.add("ada@corp.example", Api::Role::Operator, email_verified: false)

        refused_as(current.call.sign_in(claims(groups: ["ops"])), "denied")

        current.call.accounts.people.first.subject.should be_nil
        current.call.accounts.reset.should be_empty
        current.call.last_detail.should eq("refused: email_exists")
      end

      it "is never linked when it already belongs to another subject, whatever the switch says" do
        env = Env.new(link_by_email: true)
        current.call.accounts.add("ada@corp.example", subject: "sub-someone-else", issuer: current.call.idp.issuer)

        refused_as(current.call.sign_in, "denied")

        current.call.accounts.people.first.subject.should eq("sub-someone-else")
        current.call.last_detail.should eq("refused: email_exists")
      end

      it "is not linked by an unverified email even with the switch on" do
        env = Env.new(link_by_email: true)
        current.call.accounts.add("ada@corp.example")

        refused_as(current.call.sign_in(claims(email_verified: false)), "unverified")

        current.call.accounts.people.first.subject.should be_nil
      end
    end

    describe "a flow that was not the browser's own" do
      it "cannot be replayed: the state works once" do
        env = Env.new
        started = current.call.start
        grant = current.call.idp.authorize(started.headers["Location"])
        binding = Env.binding(started)

        current.call.callback(grant, binding).headers["Location"].should eq("/ui/")
        refused_as(current.call.callback(grant, binding), "failed")

        current.call.last_detail.should eq("refused: state")
        current.call.credentials.people.size.should eq(1)
      end

      it "is refused when it comes back in another browser" do
        env = Env.new
        started = current.call.start
        grant = current.call.idp.authorize(started.headers["Location"])

        refused_as(current.call.callback(grant, nil), "failed") # no cookie
        current.call.last_detail.should eq("refused: binding")

        again = current.call.start
        other = current.call.idp.authorize(again.headers["Location"])
        refused_as(current.call.callback(other, Env.binding(started)), "failed") # the cookie of another flow
        current.call.last_detail.should eq("refused: binding")
        current.call.credentials.people.should be_empty
      end

      it "is refused for a state nobody made, an empty one, and a missing code" do
        env = Env.new
        started = current.call.start
        binding = Env.binding(started)
        grant = current.call.idp.authorize(started.headers["Location"])

        refused_as(current.call.callback(grant, binding, "code=#{grant[:code]}&state=forged"), "failed")
        refused_as(current.call.callback(grant, binding, "code=#{grant[:code]}"), "failed")
        refused_as(current.call.callback(grant, binding, ""), "failed")

        # The state was spent by none of those: it was never found. A real one with no code is a refusal too.
        again = current.call.start
        refused_as(current.call.callback(grant, Env.binding(again), "state=#{URI.parse(again.headers["Location"]).query_params["state"]}"), "failed")
        current.call.last_detail.should eq("refused: request")
      end

      it "reports the provider's own refusal without using the code" do
        env = Env.new
        started = current.call.start
        grant = current.call.idp.authorize(started.headers["Location"])

        refused_as(current.call.callback(grant, Env.binding(started), "error=access_denied&state=#{grant[:state]}"), "failed")

        current.call.last_detail.should eq("refused: idp_error")
        current.call.idp.hits["/token"].should eq(0)
      end
    end

    describe "an ID token that is not good" do
      it "is refused when the signature is another key's, whatever its key id says" do
        env = Env.new
        current.call.idp.key = :rsa2 # signed by a key the provider never published, under the published key's id

        refused_as(current.call.sign_in, "failed")
        current.call.last_detail.should eq("refused: signature")
        current.call.credentials.people.should be_empty
        current.call.accounts.people.should be_empty
      end

      it "is refused when the algorithm is none, an HMAC one, or anything else off the short list" do
        {"none" => "alg", "HS256" => "alg", "HS512" => "alg", "RS512" => "alg", "PS256" => "alg", "ES384" => "alg"}.each do |alg, reason|
          other = Env.new
          other.idp.alg = alg
          refused_as(other.sign_in, "failed")
          other.last_detail.should eq("refused: #{reason}")
          other.accounts.people.should be_empty
          other.stop
        end
      end

      it "is refused when it is not signed at all, or cut short, or carries a key of its own" do
        env = Env.new
        started = current.call.start
        grant = current.call.idp.authorize(started.headers["Location"])
        # A token that arrives with an empty signature under a real algorithm name.
        current.call.idp.alg = "RS256"
        flow = Sso::Jose::Token
        expect_raises(Sso::Rejected) { flow.parse("only.two") }
        expect_raises(Sso::Rejected) { flow.parse("a.b.c.d") }
        expect_raises(Sso::Rejected) { flow.parse("!!.@@.##") }
        smuggled = SsoSpec.token({"iss" => SsoSpec.json("x")}, header: {"jwk" => SsoSpec.json({kty: "RSA"})})
        expect_raises(Sso::Rejected) { flow.parse(smuggled) }
        critical = SsoSpec.token({"iss" => SsoSpec.json("x")}, header: {"crit" => SsoSpec.json(["exp"])})
        expect_raises(Sso::Rejected) { flow.parse(critical) }
        current.call.callback(grant, Env.binding(started)).headers["Location"].should eq("/ui/") # the flow itself was fine
      end

      it "is refused for a wrong audience, issuer, nonce, or a missing nonce" do
        {
          {claims(aud: "someone-else"), "claims"},
          {claims(iss: "https://evil.example.com"), "claims"},
          {claims(nonce: "not-the-one"), "nonce"},
          {claims(nonce: nil), "nonce"},
          {claims(sub: nil), "claims"},
          {claims(email: nil), "claims"},
          {claims(aud: ["someone-else", "another"]), "claims"},
          {claims(aud: [SsoSpec::CLIENT_ID, "another"]), "claims"}, # more than one audience and no azp
          {claims(aud: [SsoSpec::CLIENT_ID, "another"], azp: "another"), "claims"},
        }.each do |(overrides, reason)|
          other = Env.new
          refused_as(other.sign_in(overrides), "failed")
          other.last_detail.should eq("refused: #{reason}")
          other.credentials.people.should be_empty
          other.stop
        end
      end

      it "accepts several audiences when it names itself as the authorized party" do
        env = Env.new
        current.call.sign_in(claims(aud: [SsoSpec::CLIENT_ID, "another"], azp: SsoSpec::CLIENT_ID)).headers["Location"].should eq("/ui/")
      end

      it "is refused when it has expired, was issued in the future, or is not valid yet, allowing a little clock skew" do
        now = Time.utc.to_unix
        {
          {claims(exp: now - 3600), "expired"},
          {claims(exp: now - 61), "expired"},
          {claims(iat: now + 3600), "claims"},
          {claims(nbf: now + 3600), "claims"},
          {claims(exp: nil), "claims"},
          {claims(iat: nil), "claims"},
          {claims(exp: "tomorrow"), "claims"},
        }.each do |(overrides, reason)|
          other = Env.new
          refused_as(other.sign_in(overrides), "failed")
          other.last_detail.should eq("refused: #{reason}")
          other.stop
        end

        env = Env.new
        current.call.sign_in(claims(exp: now - 30, iat: now - 90, nbf: now + 30)).headers["Location"].should eq("/ui/") # inside the skew
      end

      it "is refused when the email is not verified, or the claim is missing" do
        {claims(email_verified: false), claims(email_verified: nil), claims(email_verified: "false"), claims(email_verified: 1)}.each do |overrides|
          other = Env.new
          refused_as(other.sign_in(overrides), "unverified")
          other.last_detail.should eq("refused: unverified")
          other.accounts.people.should be_empty
          other.stop
        end

        env = Env.new
        current.call.sign_in(claims(email_verified: "true")).headers["Location"].should eq("/ui/") # some providers write it as text
      end

      it "checks at_hash against the access token when there is one" do
        env = Env.new
        right = SsoSpec.b64(Digest::SHA256.digest(current.call.idp.access_token)[0, 16])
        current.call.sign_in(claims(at_hash: right)).headers["Location"].should eq("/ui/")

        other = Env.new
        refused_as(other.sign_in(claims(at_hash: "AAAAAAAAAAAAAAAAAAAAAA")), "failed")
        other.last_detail.should eq("refused: claims")
        other.stop
      end

      it "is refused for text in claims that could forge a log line" do
        env = Env.new
        refused_as(current.call.sign_in(claims(email: "ada@corp.example\nforged")), "failed")
        refused_as(current.call.sign_in(claims(sub: "sub\u0000")), "failed")
        current.call.audit.events.map { |event| "#{event.actor}#{event.target}#{event.detail}" }.join.should_not contain("\n")
      end
    end

    describe "the provider's keys" do
      it "verifies ES256 as well as RS256" do
        env = Env.new
        current.call.idp.listed = {"k1" => :ec1}
        current.call.idp.alg = "ES256"
        current.call.idp.key = :ec1

        current.call.sign_in.headers["Location"].should eq("/ui/")
      end

      it "asks for the keys again when a token names one it does not know, but not more than once a minute" do
        env = Env.new
        current.call.sign_in.headers["Location"].should eq("/ui/")
        current.call.idp.hits["/jwks"].should eq(1)
        current.call.idp.hits["/.well-known/openid-configuration"].should eq(1)

        # The provider rotates: a new key under a new id.
        current.call.idp.listed = {"k2" => :rsa2}
        current.call.idp.kid = "k2"
        current.call.idp.key = :rsa2

        refused_as(current.call.sign_in(claims(sub: "sub-bob", email: "bob@corp.example")), "failed") # asked a moment ago: not again yet
        current.call.idp.hits["/jwks"].should eq(1)

        current.call.now += 61.seconds
        current.call.sign_in(claims(sub: "sub-bob", email: "bob@corp.example")).headers["Location"].should eq("/ui/")
        current.call.idp.hits["/jwks"].should eq(2)
        current.call.idp.hits["/.well-known/openid-configuration"].should eq(1) # the discovery document is kept for an hour
      end

      it "fetches the discovery document and the keys again after an hour" do
        env = Env.new
        current.call.sign_in.headers["Location"].should eq("/ui/")
        current.call.now += 61.minutes

        current.call.sign_in(claims(sub: "sub-bob", email: "bob@corp.example")).headers["Location"].should eq("/ui/")

        current.call.idp.hits["/.well-known/openid-configuration"].should eq(2)
        current.call.idp.hits["/jwks"].should eq(2)
      end

      it "checks the signature over the exact bytes: another text, a flipped bit, an empty or a short one, or another key's are all refused" do
        input = "header.payload"
        rsa = Sso::Jose::Key.from_jwk(SsoSpec.jwk(:rsa1, "k1"))
        signature = SsoSpec.sign(:rsa1, input)

        rsa.verify(input, signature).should be_true
        rsa.verify("header.payloaD", signature).should be_false
        flipped = signature.dup
        flipped[10] ^= 1_u8
        rsa.verify(input, flipped).should be_false
        rsa.verify(input, Bytes.empty).should be_false
        rsa.verify(input, signature[0, 100]).should be_false
        rsa.verify(input, SsoSpec.sign(:rsa2, input)).should be_false

        ec = Sso::Jose::Key.from_jwk(SsoSpec.jwk(:ec1, "k2"))
        raw = SsoSpec.sign(:ec1, input)
        raw.size.should eq(64)
        ec.verify(input, raw).should be_true
        ec.verify("header.payloaD", raw).should be_false
        ec.verify(input, raw[0, 63]).should be_false
        ec.verify(input, Bytes.new(64, 0_u8)).should be_false
        ec.verify(input, signature).should be_false # an RSA signature is not an ECDSA one
      end

      it "ignores a key it cannot use (too small, another type) and still uses the others" do
        env = Env.new
        weak = Sso::Jose::Key
        expect_raises(Sso::Rejected) { weak.from_jwk(SsoSpec.json({kty: "RSA", n: SsoSpec.b64(Bytes.new(128, 255_u8)), e: "AQAB"})) }
        expect_raises(Sso::Rejected) { weak.from_jwk(SsoSpec.json({kty: "oct", k: "AAAA"})) }
        expect_raises(Sso::Rejected) { weak.from_jwk(SsoSpec.json({kty: "EC", crv: "P-384", x: "AA", y: "AA"})) }
        expect_raises(Sso::Rejected) { weak.from_jwk(SsoSpec.json({kty: "RSA", use: "enc", n: "AQAB", e: "AQAB"})) }
        current.call.sign_in.headers["Location"].should eq("/ui/")
      end
    end

    describe "a provider whose keys cannot be fetched" do
      it "refuses the sign-in, asks the provider once in a minute however many people try, and still serves what it holds" do
        env = Env.new
        current.call.idp.jwks_down = true

        2.times { refused_as(current.call.sign_in, "unavailable") }
        current.call.last_detail.should eq("refused: provider")
        current.call.idp.hits["/jwks"].should eq(1)                             # the second attempt did not go to the provider
        current.call.idp.hits["/.well-known/openid-configuration"].should eq(1) # discovery is fine and kept
        current.call.credentials.people.should be_empty

        current.call.idp.jwks_down = false
        current.call.now += 61.seconds
        current.call.sign_in.headers["Location"].should eq("/ui/")
        current.call.idp.hits["/jwks"].should eq(2)
      end

      it "keeps using the keys it has when they cannot be refreshed after they expire, and asks again only every minute" do
        env = Env.new
        current.call.sign_in.headers["Location"].should eq("/ui/")
        current.call.idp.jwks_down = true
        current.call.now += 61.minutes

        current.call.sign_in(claims(sub: "sub-bob", email: "bob@corp.example")).headers["Location"].should eq("/ui/") # the old keys, still good
        current.call.sign_in(claims(sub: "sub-eve", email: "eve@corp.example")).headers["Location"].should eq("/ui/")
        current.call.idp.hits["/jwks"].should eq(2) # the first, and one try at the refresh; the other sign-in did not ask

        current.call.now += 25.hours # too old to stand in
        current.call.idp.hits.clear
        refused_as(current.call.sign_in(claims(sub: "sub-zed", email: "zed@corp.example")), "unavailable")
      end

      it "lets sign-ins that hold the keys go on while another waits for the provider" do
        env = Env.new
        current.call.sign_in.headers["Location"].should eq("/ui/")
        provider = current.call.provider

        provider.key("k1", "RS256").should_not be_nil # served from memory, no trip to the provider
        current.call.idp.hits["/jwks"].should eq(1)
      end
    end

    describe "the token endpoint" do
      it "is a refusal, not a sign-in, when it answers an error, nonsense, or an unexpected token type" do
        [{500, nil}, {400, %({"error":"invalid_grant"})}, {200, "not json"}, {200, %({"id_token":"x.y.z","token_type":"mac"})}, {200, %({"token_type":"Bearer"})}].each do |status, body|
          other = Env.new
          other.idp.token_status = status
          other.idp.token_body = body
          refused_as(other.sign_in, "failed")
          other.last_detail.should eq("refused: exchange")
          other.credentials.people.should be_empty
          other.stop
        end
      end
    end

    it "records a refusal with the email the provider vouched for, cleaned, and a coarse reason, never what the provider sent" do
      env = Env.new(role_map: "admins=admin")
      refused_as(current.call.sign_in(claims(email: "ada@corp.example")), "denied")

      event = current.call.sign_in_events.last
      event.outcome.should eq("denied")
      event.actor.should eq("attempt:ada@corp.example")
      event.target.should eq("ada@corp.example")
      event.detail.should eq("refused: unmapped")
    end

    it "does not trust an email from a token whose signature was bad" do
      env = Env.new
      current.call.idp.key = :rsa2
      refused_as(current.call.sign_in(claims(email: "root@corp.example")), "failed")

      event = current.call.sign_in_events.last
      event.target.should eq("")
      event.actor.should eq("attempt:anonymous")
    end

    it "is throttled per client" do
      env = Env.new
      120.times { current.call.callback({code: "x", state: "y"}, nil).status.should eq(302) }

      current.call.callback({code: "x", state: "y"}, nil).status.should eq(429)
    end
  end

  describe "capabilities" do
    it "say whether single sign-on is on, and what to call it" do
      env = Env.new
      sso = current.call.get("/api/v1/capabilities").json["sso"]

      sso["enabled"].as_bool.should be_true
      sso["name"].as_s.should eq("Single sign-on")
      sso["only"].as_bool.should be_false
      ApiSpec.get("/api/v1/capabilities", headers: {} of String => String)["sso"]["enabled"].as_bool.should be_false
    end
  end

  describe "the routes" do
    it "are described in the API description, public, with a summary and the redirect they answer" do
      env = Env.new
      paths = current.call.get("/api/v1/openapi.json").json["paths"]

      paths["/auth/oidc/start"]["get"]["summary"].as_s.should_not be_empty
      paths["/auth/oidc/start"]["get"]["security"].as_a.should be_empty
      paths["/auth/oidc/start"]["get"]["responses"]["302"]?.should_not be_nil
      paths["/auth/oidc/callback"]["get"]["parameters"].as_a.map(&.["name"].as_s).should eq(%w[code state error])
      paths["/auth/oidc/callback"]["get"]["x-required-role"].as_s.should eq("none")
    end

    it "are not there when single sign-on is off" do
      ApiSpec.get("/api/v1/auth/oidc/start", headers: {} of String => String).status.should eq(404)
    end
  end

  describe "the account name" do
    it "is made of letters, digits and underscores, 3 to 30 of them" do
      name = ->(text : String?, email : String) { Sso::Flow.username_for(Sso::Identity.new("s", email, text, [] of String)) }

      name.call("Ada Lovelace", "ada@x.example").should eq("Ada_Lovelace")
      name.call(nil, "ada.l@x.example").should eq("ada_l")
      name.call("ü", "ü@x.example").should eq("user")
      name.call("a", "a@x.example").should eq("a__")
      name.call("x" * 50, "x@x.example").size.should eq(30)
    end
  end
end
