require "./support"

# The API's auth rules written as an Azu configuration (`Api::AzuAuth`) must refuse exactly as `Api::Handler` does:
# the same status and error code for the same caller, route and headers. Azu's authentication stage and its router hooks
# run on the router's own configuration; `Api::Handler` runs its pipeline; both see the same table of calls.
private class PersonaAuthenticator < JoobQUI::Api::Authenticator
  PEOPLE = {
    "viewer"    => JoobQUI::Api::Principal.new("v", cookie: false, role: JoobQUI::Api::Role::Viewer),
    "operator"  => JoobQUI::Api::Principal.new("o", cookie: false, role: JoobQUI::Api::Role::Operator),
    "admin"     => JoobQUI::Api::Principal.new("a", cookie: false, role: JoobQUI::Api::Role::Admin),
    "cookie"    => JoobQUI::Api::Principal.new("c", cookie: true, role: JoobQUI::Api::Role::Operator),
    "enrolling" => JoobQUI::Api::Principal.new("e", cookie: true, role: JoobQUI::Api::Role::Operator, enrolling: true),
    "ended"     => JoobQUI::Api::Principal.new("x", cookie: true, role: JoobQUI::Api::Role::Operator, alive: -> { false }),
  }

  def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
    PEOPLE[context.request.headers["X-Persona"]?]?
  end
end

private def build_router : JoobQUI::Api::Router
  router = JoobQUI::Api::Router.new
  ok = ->(req : JoobQUI::Api::Request) { JoobQUI::Api::Response.no_content }
  router.get("/capabilities", summary: "public", &ok)
  router.get("/queues", summary: "viewer", &ok)
  router.post("/queues/:name/pause", summary: "operator", &ok)
  router.get("/users", role: JoobQUI::Api::Role::Admin, summary: "admin", &ok)
  router.get("/session", summary: "enrolment exempt", &ok)
  router.post("/session", role: JoobQUI::Api::Role::Viewer, summary: "public write", &ok)
  router
end

private def code_of(body : String) : String?
  JSON.parse(body)["error"]?.try(&.["code"]?.try(&.as_s?)) rescue nil
end

# Success is success whichever 2xx the route's action chose; a refusal is its status and the code in its body.
private def outcome(context, io) : {Int32, String?}
  status = context.response.status_code
  return {200, nil} if status < 300

  io.rewind
  {status, code_of(HTTP::Client::Response.from_io(io).body)}
end

private def through_api(router, method, path, headers) : {Int32, String?}
  handler = JoobQUI::Api::Handler.new(router, PersonaAuthenticator.new)
  io = IO::Memory.new
  request = HTTP::Request.new(method, "/api/v1#{path}", HTTP::Headers.new.tap { |h| headers.each { |k, v| h[k] = v } })
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(io))
  handler.call(context)
  context.response.flush
  context.response.close
  outcome(context, io)
end

private def through_azu(router, method, path, headers) : {Int32, String?}
  config = router.config
  config.auth.authenticator = JoobQUI::Api::AzuAuthenticator.new(PersonaAuthenticator.new)
  config.install_preset_hooks!
  stage = Azu::Handler::Authentication.new(nil, config)
  stage.next = ->(context : HTTP::Server::Context) { config.router.process(context); nil }
  io = IO::Memory.new
  request = HTTP::Request.new(method, path, HTTP::Headers.new.tap { |h| headers.each { |k, v| h[k] = v } })
  context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(io))
  stage.call(context)
  context.response.flush
  context.response.close
  outcome(context, io)
end

# A bearer caller of a public write route without the CSRF header: the API lets it through (bearer tokens are exempt
# from the header everywhere); Azu's guard does not know the caller on a public route, so it asks for the header.
# Decide at the pipeline swap whether that matters; until then it is pinned below, not hidden.
private def known_difference?(method, path, headers) : Bool
  method == "POST" && path == "/session" && %w[viewer operator admin].includes?(headers["X-Persona"]?) && !headers.has_key?("X-Requested-With")
end

describe JoobQUI::Api::AzuAuth do
  it "pins the one known difference: Azu's CSRF guard asks a bearer caller of a public write route for the header" do
    headers = {"X-Persona" => "operator"}
    through_api(build_router, "POST", "/session", headers).should eq({200, nil})
    through_azu(build_router, "POST", "/session", headers).should eq({403, "csrf"})
  end

  it "refuses as the API's own pipeline does" do
    csrf = {"X-Requested-With" => "joobqui"}
    cases = [] of {String, String, Hash(String, String)}
    %w[none viewer operator admin cookie enrolling ended].each do |who|
      base = who == "none" ? {} of String => String : {"X-Persona" => who}
      {"GET /capabilities", "GET /queues", "POST /queues/a/pause", "GET /users", "GET /session", "POST /session", "GET /nope", "DELETE /queues"}.each do |call|
        method, path = call.split(' ', 2)
        cases << {method, path, base}
        cases << {method, path, base.merge(csrf)}
      end
    end

    mismatches = cases.compact_map do |(method, path, headers)|
      next if known_difference?(method, path, headers)

      api = through_api(build_router, method, path, headers)
      azu = through_azu(build_router, method, path, headers)
      "#{method} #{path} #{headers.inspect}: api=#{api} azu=#{azu}" unless api == azu
    end
    mismatches.should eq([] of String)
  end
end
