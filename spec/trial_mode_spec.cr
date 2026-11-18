require "spec"
require "./api/route_support"
require "../src/services/api"
require "azu/testing"

# Trial mode (#111): a self-hosted server that never connected to the portal runs on its organization's 14-day trial
# Pro key alone. While the key is valid the console is open; once it expires the console locks and the SDK gateway
# keeps serving, as on a server whose paid licence lapsed.
module TrialModeSpec
  alias L = JoobQUI::Licensing

  KID    = "trial-spec"
  SEED   = Random::Secure.random_bytes(32)
  RING   = {KID => L::Ed25519.public_key_for(SEED)}
  NO_ENV = {} of String => String

  def self.key(type = L::ProToken::Type::Trial, org : String = UUID.random.to_s, expires_at : Time = Time.utc + 14.days,
               seed : Bytes = SEED) : String
    L::ProToken.mint(subject: org, type: type, tier: "trial", servers: 1, issued_at: expires_at - 14.days,
      expires_at: expires_at, signing_key: seed, kid: KID, deployment: type.paid? ? UUID.random.to_s : nil)
  end

  def self.settings(key : String) : L::Settings?
    L::Settings.trial({"JOOBQ_PRO_LICENSE" => key}, RING)
  end

  class Probe
    include Azu::Routable
    getter calls = 0

    def call(context : ::HTTP::Server::Context)
      @calls += 1
      context.response.content_type = "application/json"
      context.response << "{}"
    end
  end

  # A portal that must never be called.
  class NoPortal < L::LicenseHTTP
    getter calls = 0

    def post(path : String, params : URI::Params) : JSON::Any
      @calls += 1
      raise L::Failure.new(503, "license_service_unavailable")
    end

    def post_json(path : String, body : String) : JSON::Any
      @calls += 1
      raise L::Failure.new(503, "license_service_unavailable")
    end
  end
end

alias TM = TrialModeSpec

describe "Trial mode: a server on its trial key alone" do
  it "takes a genuine trial key as the server's settings, bound to the key's organization" do
    org = UUID.random
    settings = TM.settings(TM.key(org: org.to_s)).not_nil!
    settings.trial?.should be_true
    settings.verified?.should be_true
    settings.source.should eq("trial")
    settings.organization_id.should eq(org)
  end

  it "reads the key from the file JOOBQ_PRO_LICENSE_FILE names" do
    file = File.tempfile("trial-key")
    File.write(file.path, TM.key + "\n")
    TM::L::Settings.trial({"JOOBQ_PRO_LICENSE_FILE" => file.path}, TM::RING).should_not be_nil
  ensure
    file.try(&.delete)
  end

  it "does not start on a paid key, a forged key, a key that is not one, or no key" do
    TM.settings(TM.key(TM::L::ProToken::Type::Paid)).should be_nil
    TM.settings(TM.key(seed: Random::Secure.random_bytes(32))).should be_nil
    TM.settings("not-a-key").should be_nil
    TM.settings(TM.key(org: "not-a-uuid")).should be_nil
    TM::L::Settings.trial(TM::NO_ENV, TM::RING).should be_nil
  end

  it "is not trial mode, and does not crash, when the key override cannot be read" do
    TM::L::Settings.trial({"JOOBQ_PRO_LICENSE" => TM.key, "JOOBQ_PRO_PUBLIC_KEYS" => "not json"}).should be_nil
  end

  it "falls back to the trial key only when no licence is saved" do
    env = {"JOOBQ_PRO_LICENSE" => TM.key}
    expect_raises(TM::L::Failure, "license_not_connected") { TM::L::Settings.from_store(nil, TM::NO_ENV) }
    # With the production key ring this spec key does not verify, so from_store still refuses it.
    expect_raises(TM::L::Failure, "license_not_connected") { TM::L::Settings.from_store(nil, env) }
  end

  it "is eligible until the key expires, without a restart and without calling the portal" do
    expires = Time.utc + 3.days
    settings = TM.settings(TM.key(expires_at: expires)).not_nil!
    portal = TM::NoPortal.new
    verifier = TM::L::DeploymentVerifier.new(settings, http: portal, pro_public_keys: TM::RING)
    verifier.eligible?.should be_true
    verifier.eligible?(expires - 1.second).should be_true
    verifier.eligible?(expires).should be_false
    verifier.status.should eq("trial")
    verifier.tier.should eq("pro")
    verifier.sso_allowed?.should be_false
    verifier.paid_until.should eq(Time.unix(expires.to_unix))
    verifier.heartbeat!(active_users: 0, version: "spec").eligible.should be_true
    verifier.first_check_in!.should be_false
    verifier.start_background_heartbeat!
    portal.calls.should eq(0)
  end

  it "starts on an expired trial key with the console locked" do
    settings = TM.settings(TM.key(expires_at: Time.utc - 1.day)).not_nil!
    verifier = TM::L::DeploymentVerifier.new(settings, http: TM::NoPortal.new, pro_public_keys: TM::RING)
    verifier.eligible?.should be_false
    verifier.status.should eq("expired")
  end

  it "hands joobq-pro the trial key, valid or expired, and no other organization's" do
    key = TM.key
    settings = TM.settings(key).not_nil!
    TM::L::ProKeyBinding.choose(settings, nil, {"JOOBQ_PRO_LICENSE" => key}, keys: TM::RING, bundled: nil).should eq(key)
    TM::L::ProKeyBinding.choose(settings, nil, {"JOOBQ_PRO_LICENSE" => TM.key}, keys: TM::RING, bundled: nil).should be_nil
    ended = TM.key(expires_at: Time.utc - 1.day)
    TM::L::ProKeyBinding.choose(TM.settings(ended), nil, {"JOOBQ_PRO_LICENSE" => ended}, keys: TM::RING, bundled: nil).should eq(ended)
  end

  it "opens the setup page only for missing connections" do
    none = TM::NO_ENV
    JoobQUI::Bootstrap.setup_required?(nil, [] of String, none, license_required: true).should be_true
    JoobQUI::Bootstrap.setup_required?(nil, [] of String, none, license_required: true, trial: true).should be_true
    connected = {"DATABASE_URL" => "postgres://db/x", "REDIS_URL" => "redis://r"}
    JoobQUI::Bootstrap.setup_required?(nil, [] of String, connected, license_required: true).should be_true
    JoobQUI::Bootstrap.setup_required?(nil, [] of String, connected, license_required: true, trial: true).should be_false
  end

  it "serves the console while the trial runs; after it the console answers 402 and the SDK gateway keeps serving" do
    saved = JoobQUI::Settings::Live.value("JOOBQUI_SDK_TOKEN")
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "t" * 40} of String => String?)
    sdk = HTTP::Headers{"Authorization" => "Bearer #{"t" * 40}"}
    {Time.utc + 3.days => 200, Time.utc - 1.minute => 402}.each do |expires, console_status|
      settings = TM.settings(TM.key(expires_at: expires)).not_nil!
      verifier = TM::L::DeploymentVerifier.new(settings, http: TM::NoPortal.new, pro_public_keys: TM::RING)
      probe = TM::Probe.new
      app = Azu::App.new
      app.router.get("/api/v1/queues", probe)
      app.router.get("/api/v1/sdk/probe", probe)
      app.router.get("/api/v1/settings", probe)
      client = Azu::Testing::Client.new(app, [TM::L::LicensedGate.new(settings, verifier)] of HTTP::Handler)
      begin
        client.get("/api/v1/queues").status_code.should eq(console_status)
        client.get("/api/v1/sdk/probe", headers: sdk).status_code.should eq(200)
        client.get("/api/v1/settings").status_code.should eq(200)       # stays reachable, to connect a paid licence
        client.get("/api/v1/saas/start").status_code.should_not eq(302) # no "Sign in with JoobQ" in trial mode
        JSON.parse(client.get("/api/v1/license").body)["joobq_sign_in"].as_bool.should be_false
      ensure
        client.close
      end
    end
  ensure
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => saved} of String => String?)
  end
end
