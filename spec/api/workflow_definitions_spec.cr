require "./workflow_support"

private alias Resource = JoobQUI::Api::Resources::WorkflowDefinitions

private def definitions(cache_for : Time::Span = 0.seconds)
  Resource.new(WfSpec.engine, ApiSpec.store.redis, cache_for)
end

# Publishes `count` definitions named `<prefix>-0000`, `<prefix>-0001`, ... the way a worker that registered them would.
private def publish(count : Int32, prefix : String = "wf") : Array(String)
  cache = JoobQPro::Workflows::DefinitionCache.new(WfSpec.engine)
  Array.new(count) do |index|
    name = "#{prefix}-#{index.to_s.rjust(4, '0')}"
    cache.register(JoobQPro::Workflows::Definition.new(name, [JoobQPro::Workflows::Step.signal("approval", "approve")]).validate!)
    name
  end
end

# A server of its own, so the list it keeps is not one an earlier spec read.
private def fresh_server
  authenticator = JoobQUI::Api::Authenticators.new([JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)])] of JoobQUI::Api::Authenticator)
  JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store)
end

describe "GET /workflow-definitions" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  # The server registers `smoke-test` when it is built, and a reset wipes that only after the first spec, so these
  # look at the names they published themselves.
  describe "the names" do
    it "are the registered ones, sorted, once each whatever their versions" do
      WfSpec.register(WfSpec.updatable(1), WfSpec.ledger, WfSpec.updatable(2))

      names = definitions.names
      names.select { |name| {"ledger", "updatable"}.includes?(name) }.should eq(["ledger", "updatable"])
      names.should eq(names.sort.uniq)
    end

    it "do not include a name nobody registered" do
      definitions.names.should_not contain("ledger")
    end

    it "include a name that a worker published without this server" do
      JoobQPro::Workflows::DefinitionCache.new(WfSpec.engine).register(WfSpec.ledger)

      definitions.names.should contain("ledger")
    end

    it "are kept for the time the list was given, because a scan reads the whole key space" do
      kept = definitions(1.hour)
      kept.names.should_not contain("ledger")

      WfSpec.register(WfSpec.ledger)

      kept.names.should_not contain("ledger")
      definitions.names.should contain("ledger")
    end
  end

  describe "pages" do
    it "walk a few hundred names in order, each once, and the last page has no cursor" do
      published = publish(230)
      resource = definitions

      seen = [] of String
      cursor = nil
      pages = 0
      loop do
        page = resource.page(nil, 100, cursor)
        page.total.should be >= 230
        page.items.size.should be <= 100
        seen.concat(page.items.map(&.name))
        pages += 1
        cursor = page.next_cursor
        break unless cursor
      end

      pages.should be >= 3
      seen.should eq(seen.sort.uniq)
      (published - seen).should be_empty
    end

    it "give the first page and a cursor, and a cursor past the end an empty page" do
      publish(120)
      resource = definitions

      first = resource.page(nil, 50)
      first.items.size.should eq(50)
      first.next_cursor.should_not be_nil
      resource.page(nil, 50, JoobQUI::Api::Cursor.encode(5_000)).items.should be_empty
      resource.page(nil, 50, JoobQUI::Api::Cursor.encode(5_000)).next_cursor.should be_nil
    end
  end

  describe "search" do
    it "matches part of a name in any case, counts the matches, and pages through them" do
      publish(120, "invoice")
      publish(30, "ledger-close")
      resource = definitions

      all = resource.page("INVOICE", 25)
      all.total.should eq(120)
      all.items.map(&.name).each(&.starts_with?("invoice-").should(be_true))
      all.next_cursor.should_not be_nil

      one = resource.page("invoice-0042", 25)
      {one.total, one.items.map(&.name), one.next_cursor}.should eq({1, ["invoice-0042"], nil})
      resource.page("close-00", 25).total.should eq(30)
    end

    it "answers nothing, without a cursor, when no name matches" do
      publish(10)

      page = definitions.page("no-such-workflow")

      {page.items.size, page.total, page.next_cursor}.should eq({0, 0, nil})
    end

    it "ignores surrounding spaces and treats a blank search as none" do
      publish(5, "padded")
      resource = definitions

      resource.page("  padded-0001  ").items.map(&.name).should eq(["padded-0001"])
      resource.page("   ").total.should eq(resource.page(nil).total)
    end
  end

  describe "the route" do
    it "answers {items, next_cursor, total, truncated}, at most 200 to a page whatever it is asked for" do
      publish(260)

      reply = ApiSpec.get("/api/v1/workflow-definitions?limit=10000", on: fresh_server)

      reply.status.should eq(200)
      reply.json.as_h.keys.sort.should eq(["items", "next_cursor", "total", "truncated"])
      reply["items"].as_a.size.should eq(200)
      reply["items"].as_a.each { |item| item.as_h.keys.should eq(["name"]) }
      reply["next_cursor"].as_s.should_not be_empty
      reply["total"].as_i.should be >= 260
      reply["truncated"].as_bool.should be_false
    end

    it "uses the page size of 50 and takes q and cursor from the query" do
      publish(120, "route")
      server = fresh_server

      first = ApiSpec.get("/api/v1/workflow-definitions?q=ROUTE", on: server)
      first["items"].as_a.size.should eq(50)
      first["total"].as_i.should eq(120)

      second = ApiSpec.get("/api/v1/workflow-definitions?q=route&cursor=#{first["next_cursor"].as_s}", on: server)
      second["items"].as_a.first["name"].as_s.should eq("route-0050")
    end

    it "refuses a cursor it did not make with 422" do
      ApiSpec.get("/api/v1/workflow-definitions?cursor=zzz", on: fresh_server).status.should eq(422)
    end

    it "can be read by a viewer" do
      WfSpec.get("/api/v1/workflow-definitions", WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(200)
    end

    it "needs a sign-in" do
      AccessSpec.get("/api/v1/workflow-definitions", ({} of String => String)).status.should eq(401)
    end
  end
end
