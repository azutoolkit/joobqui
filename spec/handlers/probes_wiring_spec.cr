require "spec"
require "../../src/joobqui"
require "../api/support"

# Assumptions (RED step), for the implementer:
# - "database" is up when PostgreSQL answers `SELECT 1` AND the self-hosted migrations are applied. The readiness API in
#   the code base is `CQL::Migrator.ready?(schema.bind(db), config)`, exposed for the control plane as
#   `JoobQUI::ControlPlane::Migrations.ready?(db)`; this spec assumes the same shape for the self-hosted set:
#   `JoobQUI::Migrations.ready?(db : DB::Database | DB::Connection | DB::Transaction) : Bool`
#   (`CQL::Migrator.ready?(JOOBQ_DB.bind(db), CQL::MigratorConfig.new(auto_sync: false, migration_namespace: "JoobQUI::Migrations"))`).
# - `Probes.redis_check` and `Probes.database_check` are class methods returning Bool and never raising; `Probes.default`
#   is `Probes.new({"redis" => ->{ redis_check }, "database" => ->{ database_check }})`.
# - The negative verdicts (Redis or PostgreSQL down) cannot be provoked against the real servers here; the handler's own
#   503 behaviour is covered in probes_spec.cr.

private def readyz(handler : JoobQUI::Handlers::Probes) : {Int32, String}
  last = ->(context : HTTP::Server::Context) do
    nil
  end
  chain = HTTP::Server.build_middleware([handler] of HTTP::Handler, last)
  io = IO::Memory.new
  context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/readyz"), HTTP::Server::Response.new(io))
  chain.call(context)
  context.response.close
  {context.response.status_code, io.to_s.partition("\r\n\r\n")[2]}
end

describe "the probes wiring" do
  describe "JoobQUI::SESSION_WHITELIST_REGEX" do
    it "lets /healthz and /readyz through without a session" do
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/healthz").should be_true
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/readyz").should be_true
    end

    it "matches nothing longer or deeper" do
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/healthzz").should be_false
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/readyz/x").should be_false
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/healthz/").should be_false
    end
  end

  describe "the real checks" do
    before_each do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
    end

    it "redis_check is true when the Redis answers PONG" do
      JoobQUI::Handlers::Probes.redis_check.should be_true
    end

    it "database_check is true when PostgreSQL answers and the migrations are applied" do
      JoobQUI.migrate!
      JoobQUI::Handlers::Probes.database_check.should be_true
    end

    it "the self-hosted migrations are ready only once applied" do
      JOOBQ_DB.with_connection do |connection|
        name = "probes_spec_#{Random::Secure.hex(8)}"
        connection.exec("CREATE SCHEMA #{name}")
        connection.exec("SET search_path TO #{name}")
        begin
          JoobQUI::Migrations.ready?(connection).should be_false
          JoobQUI::Migrations.run(connection)
          JoobQUI::Migrations.ready?(connection).should be_true
        ensure
          connection.exec("RESET search_path")
          connection.exec("DROP SCHEMA #{name} CASCADE")
        end
      end
    end

    it "Probes.default answers /readyz with 200 {\"status\":\"ok\"} against the test Redis and database" do
      JoobQUI.migrate!
      status, body = readyz(JoobQUI::Handlers::Probes.default)

      status.should eq(200)
      body.should eq(%({"status":"ok"}))
    end
  end
end
