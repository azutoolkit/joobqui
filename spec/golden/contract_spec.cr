require "../api/access_support"

# The wire contract the console depends on, pinned as files under spec/golden/. The refactor onto Azu must not
# change a byte of it (see frontend/docs/api-contract.md): when a diff here is intended, regenerate with
#
#   UPDATE_GOLDEN=1 crystal spec spec/golden/contract_spec.cr
#
# and review the diff of spec/golden/*.json like any other change.
#
# `openapi.json` is the whole OpenAPI document. `routes.json` is one record per registered route and caller
# (anonymous, the operator token, the admin token), each sent an empty JSON object: status, the headers the
# console reads, the exact error envelope (code, message, details) and, for a success, only the SHAPE of the
# body (types, not values), so timestamps and ids cannot make it flaky.
module Golden
  DIR = File.join(__DIR__)

  PERSONAS = {
    "anonymous" => {} of String => String,
    "operator"  => {"Authorization" => "Bearer #{ApiSpec::TOKEN}"},
    "admin"     => {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"},
  }

  HEADERS = %w[Content-Type Cache-Control Allow Retry-After Content-Disposition Location]

  # Pretty JSON with object keys sorted, so a diff names the line that changed and nothing else.
  def self.canonical(node : JSON::Any, builder : JSON::Builder) : Nil
    if hash = node.as_h?
      builder.object do
        hash.keys.sort!.each do |key|
          builder.string(key)
          canonical(hash[key], builder)
        end
      end
    elsif list = node.as_a?
      builder.array { list.each { |item| canonical(item, builder) } }
    else
      node.to_json(builder)
    end
  end

  def self.render(node : JSON::Any) : String
    JSON.build(indent: 2) { |builder| canonical(node, builder) } + "\n"
  end

  # Types instead of values; an array is only an array.
  def self.shape(node : JSON::Any) : JSON::Any
    case raw = node.raw
    when Hash
      JSON::Any.new(raw.transform_values { |value| shape(value) })
    when Array # what is in it depends on earlier calls; the item types are pinned by openapi.json
      JSON::Any.new("array")
    when String then JSON::Any.new("string")
    when Int    then JSON::Any.new("integer")
    when Float  then JSON::Any.new("number")
    when Bool   then JSON::Any.new("boolean")
    else             JSON::Any.new("null")
    end
  end

  def self.describe(reply : ApiSpec::Reply) : JSON::Any
    record = {} of String => JSON::Any
    record["status"] = JSON::Any.new(reply.status.to_i64)
    HEADERS.each do |name|
      reply.headers[name]?.try do |value|
        stable = value.sub(/; charset=.*\z/i, "").gsub(/\d{8}T\d{6}Z/, "<utc timestamp>") # a download's name carries the time
        record[name.downcase] = JSON::Any.new(stable)
      end
    end
    record["request_id"] = JSON::Any.new(!reply.headers["X-Request-Id"]?.nil?)
    record["body"] = body_of(reply)
    JSON::Any.new(record)
  end

  private def self.body_of(reply : ApiSpec::Reply) : JSON::Any
    return JSON::Any.new("none") if reply.body.empty?

    parsed = JSON.parse(reply.body)
    error = parsed["error"]?
    return shape(parsed) unless error && reply.status >= 400

    JSON::Any.new({"error" => JSON::Any.new({"code" => error["code"], "message" => error["message"], "details" => error["details"]})})
  rescue JSON::ParseException
    JSON::Any.new("not JSON: #{reply.headers["Content-Type"]?}")
  end

  def self.routes : JSON::Any
    document = {} of String => JSON::Any
    PERSONAS.each do |persona, headers|
      AccessSpec.reset
      entries = ApiSpec.entries(AccessSpec.api.router).sort_by { |entry| "#{entry.pattern} #{entry.method}" }
      entries.each do |entry|
        path = "/api/v1" + entry.pattern.gsub(/:\w+/, "x")
        body = entry.method == "GET" ? nil : "{}"
        reply = ApiSpec.call(entry.method, path, body, headers: headers, on: AccessSpec.api)
        document["#{persona} #{entry.method} #{entry.pattern}"] = describe(reply)
      end
    end
    JSON::Any.new(document)
  end

  def self.openapi : JSON::Any
    AccessSpec.reset
    ApiSpec.get("/api/v1/openapi.json", headers: {} of String => String, on: AccessSpec.api).json
  end

  # Fails with the lines that differ (at most 40), or rewrites the file when UPDATE_GOLDEN is set.
  def self.check(name : String, actual : String) : Nil
    path = File.join(DIR, name)
    if ENV["UPDATE_GOLDEN"]?
      File.write(path, actual)
      return
    end

    fail "#{name} is missing (generate it with UPDATE_GOLDEN=1)" unless File.exists?(path)
    expected = File.read(path)
    return if expected == actual

    old_lines = expected.lines
    new_lines = actual.lines
    changes = [] of String
    {old_lines.size, new_lines.size}.max.times do |index|
      next if old_lines[index]? == new_lines[index]?
      changes << "line #{index + 1}\n  golden: #{old_lines[index]?.inspect}\n  actual: #{new_lines[index]?.inspect}"
      break if changes.size >= 40
    end
    fail "#{name} changed (regenerate with UPDATE_GOLDEN=1 if intended):\n#{changes.join("\n")}"
  end
end

describe "the wire contract" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
  end

  it "describes the same API in the OpenAPI document" do
    Golden.check("openapi.json", Golden.render(Golden.openapi))
  end

  it "answers every route as before, for an anonymous caller, an operator token and an admin token" do
    Golden.check("routes.json", Golden.render(Golden.routes))
  end

  it "answers identically when asked twice (the golden is not flaky)" do
    Golden.render(Golden.routes).should eq(Golden.render(Golden.routes))
  end
end
