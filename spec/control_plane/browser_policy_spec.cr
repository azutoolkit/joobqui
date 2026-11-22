require "./support"

private class Raises
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    raise "connection string postgres://user:secret@db/portal"
  end
end

private def answer(handlers : Array(HTTP::Handler), headers = HTTP::Headers.new) : {HTTP::Client::Response, HTTP::Server::Context}
  io = IO::Memory.new
  context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/ui/connect", headers), HTTP::Server::Response.new(io))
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
    JoobQUI::ControlPlane::CONTENT_SECURITY_POLICY.should contain("font-src 'self' data:")
  end
end
