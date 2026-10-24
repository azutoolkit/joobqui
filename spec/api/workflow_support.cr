require "./access_support"
require "./alerts_support"

# Helpers for the specs of the workflow engine features (search attributes, schedules, lifecycle). They use the access
# server (in-memory audit log) and the real engine on the spec Redis; no worker runs, so a run only moves when a spec
# ticks the orchestrator itself.
module WfSpec
  alias Engine = JoobQPro::Workflows

  ADMIN    = {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}
  OPERATOR = ApiSpec::HEADER

  def self.engine : Engine::Store
    Engine::Store.new(ApiSpec.store.redis)
  end

  # A run of this waits for the `approve` signal, so it stays open without a worker.
  def self.ledger : Engine::Definition
    Engine::Definition.new("ledger", [Engine::Step.signal("approval", "approve")]).validate!
  end

  # Takes an update that refuses input without a zip and answers with the input; `set_note` answers with a fixed text.
  def self.updatable(version : Int32 = 1) : Engine::Definition
    Engine::Definition.new("updatable", [Engine::Step.signal("approval", "approve")], version: version, updates: {
      "set_zip" => Engine::UpdateHandler.new(validate: "${update.input.zip}", message: "zip required"),
    }).validate!
  end

  # The schedule scheduler of "this process": the lease is per scheduler, so a spec that fires twice must use one.
  def self.scheduler : Engine::Scheduler
    @@scheduler ||= Engine::Scheduler.new(Engine::Schedules.new(engine))
  end

  def self.reset_scheduler : Nil
    @@scheduler = nil
  end

  # Registers the definitions with the server, as a worker or the server itself would.
  def self.register(*definitions : Engine::Definition) : Nil
    definitions.each { |definition| AccessSpec.api.register(definition) }
  end

  # Registers the attribute names most specs use, directly with the engine.
  def self.attributes : Nil
    visibility = Engine::Visibility.new(engine)
    {"customer" => Engine::AttributeType::Keyword, "total" => Engine::AttributeType::Int, "ratio" => Engine::AttributeType::Float,
     "vip" => Engine::AttributeType::Bool, "due" => Engine::AttributeType::Time,
     "api_token" => Engine::AttributeType::Keyword}.each { |name, type| visibility.register(name, type) }
  end

  def self.get(path : String, headers = OPERATOR) : ApiSpec::Reply
    AccessSpec.get(path, headers)
  end

  def self.send(method : String, path : String, body = nil, headers = OPERATOR) : ApiSpec::Reply
    AccessSpec.send(method, path, body, headers)
  end

  def self.post(path : String, body = nil, headers = OPERATOR) : ApiSpec::Reply
    send("POST", path, body, headers)
  end

  # Cookie headers for a signed-in viewer or operator.
  def self.signed_in(role : JoobQUI::Api::Role) : Hash(String, String)
    AccessSpec.login(role)
  end

  def self.start(name : String = "ledger", id : String? = nil, attributes = nil, input = nil) : JSON::Any
    body = {name: name}
    body = body.merge({id: id}) if id
    body = body.merge({search_attributes: attributes}) if attributes
    body = body.merge({input: input}) if input
    post("/api/v1/workflows", body).json
  end

  def self.audit : Array({String, String, String?, String})
    AccessSpec.audit.events.map { |event| {event.action, event.target, event.detail, event.outcome} }
  end

  # Ticks an orchestrator on a fiber while the block runs, so runs get decided (updates answered, steps scheduled).
  def self.orchestrating(&)
    store = engine
    orchestrator = Engine::Orchestrator.new(store, Engine::DefinitionCache.new(store))
    stop = ::Channel(Nil).new
    done = ::Channel(Nil).new
    spawn do
      loop do
        orchestrator.tick
        select
        when stop.receive?
          break
        when timeout(20.milliseconds)
        end
      end
    ensure
      done.send(nil)
    end
    begin
      yield
    ensure
      stop.close
      done.receive
    end
  end

  # One orchestrator pass over everything that is due.
  def self.decide : Nil
    store = engine
    Engine::Orchestrator.new(store, Engine::DefinitionCache.new(store)).tick(100)
  end
end
