require "./support"

private class Raises
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    raise "connection string postgres://user:secret@db/portal"
  end
end

private def answer(handlers : Array(HTTP::Handler), headers = HTTP::Headers.new, path = "/ui/connect") : {HTTP::Client::Response, HTTP::Server::Context}
  io = IO::Memory.new
  context = HTTP::Server::Context.new(HTTP::Request.new("GET", path, headers), HTTP::Server::Response.new(io))
  HTTP::Server.build_middleware(handlers).call(context)
  context.response.close
  {HTTP::Client::Response.from_io(io.rewind), context}
end

describe "The portal's browser policy and error reporting" do
  it "sends the policy on every answer: never framed, same-origin scripts, no sniffing" do
    response, _ = answer([JoobQUI::ControlPlane.security_headers(Hash(String, String).new), JoobQUI::ControlPlane::ApiBoundary.new, Raises.new] of HTTP::Handler)
    response.status_code.should eq(503) # the policy is set before the failure, so an error page carries it too
    response.headers["X-Frame-Options"].should eq("DENY")
    response.headers["X-Content-Type-Options"].should eq("nosniff")
    response.headers["Referrer-Policy"].should eq("strict-origin-when-cross-origin")
    policy = response.headers["Content-Security-Policy"]
    policy.should contain("frame-ancestors 'none'")
    policy.should contain("default-src 'self'")
    policy.should contain("object-src 'none'")
    response.headers["Strict-Transport-Security"]?.should be_nil # development: no HSTS on http://localhost
  end

  it "adds HSTS in production" do
    handler = JoobQUI::ControlPlane.security_headers({"CRYSTAL_ENV" => "production"})
    served, _ = answer([handler, JoobQUI::ControlPlane::ApiBoundary.new, Raises.new] of HTTP::Handler)
    served.headers["Strict-Transport-Security"].should contain("max-age=")
  end

  it "is part of the portal's handler chain, ahead of the API boundary" do
    source = File.read("src/services/control_plane/api.cr")
    source.index("ControlPlane.security_headers").not_nil!.should be < source.index("ApiBoundary.new").not_nil!
  end

  it "reports an unexpected failure with its class, frames and request id, never its message" do
    _, context = answer([JoobQUI::ControlPlane::ApiBoundary.new, Raises.new] of HTTP::Handler)
    context.response.headers["X-Request-ID"] = "req-1"
    line = IO::Memory.new
    begin
      raise "connection string postgres://user:secret@db/portal"
    rescue ex
      JoobQUI::ControlPlane::ApiBoundary.report(context, ex, line)
    end
    event = JSON.parse(line.to_s)
    event["event"].as_s.should eq("unhandled_exception")
    event["level"].as_s.should eq("error")
    event["exception"].as_s.should eq("Exception")
    event["request_id"].as_s.should eq("req-1")
    event["frames"].as_a.should_not be_empty
    line.to_s.should_not contain("secret")
  end

  it "drops the build's GitHub token from the portal process before anything runs" do
    entry = File.read("src/control.cr")
    entry.index(%(ENV.delete("GITHUB_TOKEN"))).not_nil!.should be < entry.index("CLI.run").not_nil!
  end

  it "lets the console load the fonts its build inlines" do
    JoobQUI::ControlPlane.content_security_policy.should contain("font-src 'self' data:")
  end

  describe "the script policy" do
    it "allows no inline script and no eval" do
      policy = JoobQUI::ControlPlane.content_security_policy("no-such-directory")
      policy.should contain("script-src 'self';")
      policy.split("; ").find!(&.starts_with?("script-src")).should_not contain("unsafe")
    end

    it "allows exactly the inline scripts of the build it serves, by hash" do
      directory = File.tempname("console-build")
      Dir.mkdir_p(File.join(directory, "access"))
      begin
        File.write(File.join(directory, "index.html"), <<-HTML)
          <html><head><script type="importmap">{"imports":{"#entry":"/ui/_nuxt/a.js"}}</script>
          <script type="module" src="/ui/_nuxt/a.js"></script>
          <script>window.__NUXT__={}</script>
          <script type="application/json" id="__NUXT_DATA__">[1]</script></head></html>
          HTML
        File.write(File.join(directory, "access", "index.html"), "<script>window.__NUXT__={}</script><script>other()</script>")
        JoobQUI::ScriptPolicy.reset
        sources = JoobQUI::ScriptPolicy.sources(directory).split(" ")
        hash = ->(body : String) { "'sha256-#{Base64.strict_encode(Digest::SHA256.digest(body))}'" }
        sources.first.should eq "'self'"
        sources[1..].sort.should eq [hash.call(%({"imports":{"#entry":"/ui/_nuxt/a.js"}})), hash.call("window.__NUXT__={}"), hash.call("other()")].sort
        JoobQUI::ControlPlane.content_security_policy(directory).should contain("script-src 'self' 'sha256-")
      ensure
        FileUtils.rm_rf(directory)
        JoobQUI::ScriptPolicy.reset
      end
    end

    # The files were read from JOOBQUI_UI_DIR and the hashes from public/ui: with the console anywhere but the
    # image's directory, the page arrived with a policy that blocked its own scripts.
    it "is computed from the directory the console is served from, when JOOBQUI_UI_DIR names another one" do
      directory = File.tempname("console-build")
      Dir.mkdir_p(directory)
      # Nothing on the way to a console page asks the database anything, so one that is not there will do.
      db = DB.open("postgres://localhost:1/none?initial_pool_size=0&max_pool_size=2&connect_timeout=0.1&retry_attempts=0")
      begin
        File.write(File.join(directory, "index.html"), "<html><head><script>window.__NUXT__={}</script></head></html>")
        JoobQUI::ScriptPolicy.reset
        handlers = JoobQUI::ControlPlane.api_handlers(JoobQUI::ControlPlane::PostgresReadiness.new(db), "m" * 32,
          JoobQUI::ControlPlane::PostgresAuthenticator.new(db), {"JOOBQUI_UI_DIR" => directory})
        response, _ = answer(handlers, path: "/ui/")
        response.status_code.should eq(200)
        response.body.should contain("window.__NUXT__={}")
        allowed = "'sha256-#{Base64.strict_encode(Digest::SHA256.digest("window.__NUXT__={}"))}'"
        response.headers["Content-Security-Policy"].should contain("script-src 'self' #{allowed};")
      ensure
        db.close
        FileUtils.rm_rf(directory)
        JoobQUI::ScriptPolicy.reset
      end
    end

    it "is computed from the image's directory when JOOBQUI_UI_DIR is unset or blank" do
      JoobQUI::ControlPlane.ui_dir(Hash(String, String).new).should eq("public/ui")
      JoobQUI::ControlPlane.ui_dir({"JOOBQUI_UI_DIR" => "  "}).should eq("public/ui")
    end
  end
end
