require "./workflow_support"

# The role every route of the workflow features needs, written out: a change here is a decision, not an accident.
private ROUTES = {
  "GET /workflow-attributes"                 => "viewer",
  "POST /workflow-attributes"                => "admin",
  "POST /workflows/:id/attributes"           => "operator",
  "GET /workflows/:id/runs"                  => "viewer",
  "POST /workflows/:id/continue-as-new"      => "operator",
  "POST /workflows/:id/replay"               => "operator",
  "POST /workflows/:id/migrate"              => "operator", # force is checked in the action: admin
  "POST /workflows/:id/updates/:name"        => "operator",
  "GET /workflows/:id/updates/:update_id"    => "viewer",
  "GET /workflow-schedules"                  => "viewer",
  "GET /workflow-schedules/:id"              => "viewer",
  "POST /workflow-schedules"                 => "admin",
  "PUT /workflow-schedules/:id"              => "admin",
  "DELETE /workflow-schedules/:id"           => "admin",
  "POST /workflow-schedules/:id/pause"       => "operator",
  "POST /workflow-schedules/:id/resume"      => "operator",
  "POST /workflow-schedules/:id/trigger"     => "operator",
  "POST /workflow-schedules/:id/backfill"    => "operator",
  "GET /workflow-scheduler"                  => "viewer",
  "GET /workflow-retention"                  => "viewer",
  "GET /workflow-builds"                     => "viewer",
  "GET /workflow-builds/pinned"              => "viewer",
  "POST /workflow-builds/:build/promote"     => "admin",
  "POST /workflow-builds/:build/retire"      => "admin",
  "POST /workflow-builds/:build/repin"       => "admin",
  "POST /workflows/:id/repin"                => "admin",
  "POST /workflows/:id/scopes/:scope/cancel" => "operator",
  "GET /workflow-archive"                    => "viewer",
  "GET /workflow-archive/:id"                => "viewer",
  "POST /workflow-archive/:id/replay"        => "operator",
  "GET /workflow-definitions"                => "viewer",
}

describe "roles of the workflow features" do
  it "gives every route the role the contract names, and the OpenAPI document says the same" do
    entries = ApiSpec.entries(AccessSpec.server.router).to_h { |entry| {"#{entry.method} #{entry.pattern}", entry} }

    ROUTES.each do |route, role|
      entry = entries[route]? || fail("#{route} is not registered")
      {route, entry.role}.should eq({route, role})
      entry.summary.to_s.should_not be_empty
    end
  end

  it "has no other route under the new paths" do
    new_paths = %w[/workflow-attributes /workflow-schedules /workflow-scheduler /workflow-retention /workflow-builds /workflow-archive /workflow-definitions]
    extra = ApiSpec.entries(AccessSpec.server.router).select { |entry| new_paths.any? { |path| entry.pattern.starts_with?(path) } }.map { |entry| "#{entry.method} #{entry.pattern}" }

    (extra - ROUTES.keys).should eq([] of String)
  end

  it "turns away a viewer from every state-changing route with forbidden_role, before anything runs" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    cookie = WfSpec.signed_in(JoobQUI::Api::Role::Viewer)

    ROUTES.each do |route, role|
      method, pattern = route.split(' ', 2)
      next if method == "GET"

      path = "/api/v1" + pattern.gsub(/:\w+/, "x")
      reply = AccessSpec.send(method, path, ({} of String => String), cookie)
      {route, reply.status, reply["error"]["code"].as_s}.should eq({route, 403, "forbidden_role"})
    end
  end

  it "turns away an operator from the admin routes" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset

    ROUTES.each do |route, role|
      next unless role == "admin"

      method, pattern = route.split(' ', 2)
      reply = AccessSpec.send(method, "/api/v1" + pattern.gsub(/:\w+/, "x"), ({} of String => String), WfSpec::OPERATOR)
      {route, reply.status}.should eq({route, 403})
    end
  end
end
