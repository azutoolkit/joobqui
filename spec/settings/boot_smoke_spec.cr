require "spec"
require "json"

# Settings::Boot runs before the application is required (src/self_hosted.cr). Its checks call into the API layer
# (single sign-on configuration, search attributes, roles) whose files' top-level code has not run at that point. This
# compiles and runs a program in that order with saved values that break the rules, and checks that it starts, leaves
# them out, fails closed, and then loads the application with the result.
#
# It compiles a second whole program, which next to a full `crystal spec` (whose compiler stays in memory) can exhaust a
# small machine's memory, so it runs on request: SETTINGS_BOOT_SMOKE=1 crystal spec spec/settings/boot_smoke_spec.cr
describe "the settings step of the self-hosted start" do
  it "runs before the application is loaded, leaves out what would stop the start, and fails closed" do
    pending!("compiles a second program: run with SETTINGS_BOOT_SMOKE=1") unless ENV["SETTINGS_BOOT_SMOKE"]? == "1"
    pending!("needs the spec environment (JOOBQ_ENV=test)") unless ENV["JOOBQ_ENV"]? == "test"
    source = File.expand_path("../support/settings_boot_smoke.cr", __DIR__)
    output = IO::Memory.new
    env = {"CRYSTAL_ENV" => "production", "JOOBQUI_PUBLIC_URL" => "https://q.example"}
    status = Process.run("crystal", ["run", "--no-debug", source], env: env, output: output, error: output)
    text = output.to_s
    status.success?.should be_true, text.lines.last(20).join("\n")
    summary = JSON.parse(text.lines.find!(&.starts_with?("{\"filled\"")))
    summary["filled"].as_a.map(&.as_s).should eq(["JOOBQUI_OIDC_ONLY", "JOOBQUI_SESSION_TTL_MINUTES", "JOOBQUI_SIGNUP"])
    summary["issuer"].raw.should be_nil
    summary["signup"].as_s.should eq("closed")
    summary["not_applied"].as_a.map(&.as_s).should eq(%w[JOOBQUI_OIDC_ISSUER JOOBQUI_OIDC_ONLY JOOBQUI_REQUIRE_EMAIL_VERIFICATION JOOBQUI_SIGNUP])
    text.should contain("ERROR-LINE the setting JOOBQUI_OIDC_ISSUER saved in the console was not applied")
    text.should contain("single sign-on is OFF")
    text.should contain("email verification is OFF")
    text.should contain("passwords work for EVERY account")
    text.should contain("APP-LOADED closed")
  end

  # The setup page saves Redis as a host and a port in the bootstrap file, which fills the environment after the
  # program started. JoobQ reads its configuration at program start, so the application has to load it again.
  it "uses a Redis host and port that reach the environment after the program started" do
    pending!("compiles a second program: run with SETTINGS_BOOT_SMOKE=1") unless ENV["SETTINGS_BOOT_SMOKE"]? == "1"
    pending!("needs the spec environment (JOOBQ_ENV=test)") unless ENV["JOOBQ_ENV"]? == "test"
    source = File.expand_path("../support/redis_boot_smoke.cr", __DIR__)
    output = IO::Memory.new
    # An address of its own, which nothing answers: loading the application connects to no Redis, and the address must
    # differ from JoobQ's default and from config/joobq.production.yml (localhost:6379), whatever Redis the specs use.
    env = {"CRYSTAL_ENV" => "production", "JOOBQUI_PUBLIC_URL" => "https://q.example", "REDIS_HOST" => nil, "REDIS_PORT" => nil,
           "REDIS_URL" => nil, "SMOKE_REDIS_HOST" => "saved-by-the-setup-page.invalid", "SMOKE_REDIS_PORT" => "6400"}
    status = Process.run("crystal", ["run", "--no-debug", source], env: env, output: output, error: output)
    text = output.to_s
    status.success?.should be_true, text.lines.last(20).join("\n")
    text.lines.find!(&.starts_with?("REDIS-STORE")).should eq("REDIS-STORE saved-by-the-setup-page.invalid:6400")
  end
end
