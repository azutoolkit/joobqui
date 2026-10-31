require "./management"

module JoobQUI::ControlPlane
  record AlertTarget, id : UUID, organization : UUID, environment : UUID, revision : Int64, definition : String

  abstract class AlertObservations
    abstract def targets(after : UUID) : Array(AlertTarget)
    abstract def observe(target : AlertTarget, observation : String) : Nil
  end

  class AlertEvaluator
    @cursor = UUID.empty

    def initialize(@observations : AlertObservations, @directory : T::Directory, @provider : StoreProvider, @leadership : T::Leadership); end

    # Eight rules at a time, once per maintenance tick, elected across replicas.
    # No notification promise: the UI reports persisted threshold observations.
    def tick : Nil
      @leadership.with_leader(7_426_121_004_i64) do
        targets = @observations.targets(@cursor)
        @cursor = targets.last?.try(&.id) || UUID.empty
        done = ::Channel(Nil).new(8)
        targets.each do |target|
          spawn do
            begin
              evaluate(target)
            rescue
              STDERR.puts({event: "alert_observation_failed"}.to_json)
            ensure
              done.send(nil)
            end
          end
        end
        targets.size.times { done.receive }
      end
    end

    def evaluate(target : AlertTarget) : Nil
      definition = JSON.parse(target.definition)
      observation = if !definition["enabled"].as_bool
                      {status: "disabled"}.to_json
                    else
                      env = @directory.find(T::Scope.new(target.organization, target.environment))
                      if env && env.status != "disabled"
                        lease = @provider.acquire(env)
                        values = lease.store.telemetry
                        value = values[definition["metric"].as_s].as_i64
                        {status: value >= definition["threshold"].as_i64 ? "firing" : "healthy", value: value}.to_json
                      else
                        {status: "unverified", reason: "environment_disabled"}.to_json
                      end
                    end
      @observations.observe(target, observation)
    rescue
      @observations.observe(target, {status: "unverified", reason: "telemetry_unavailable"}.to_json)
    ensure
      lease.try(&.close)
    end
  end

  class PostgresAlertObservations < AlertObservations
    def initialize(@db : DB::Database); end

    def targets(after : UUID) : Array(AlertTarget)
      @db.query_all("SELECT id,organization_id,environment_id,revision,definition::text FROM control_alert_rules WHERE id>$1 ORDER BY id LIMIT 8", after) do |r|
        AlertTarget.new(r.read(UUID), r.read(UUID), r.read(UUID), r.read(Int64), r.read(String))
      end
    end

    def observe(target : AlertTarget, observation : String) : Nil
      @db.transaction do |tx|
        c = tx.connection
        prior = c.query_one?("SELECT observation->>'status' FROM control_alert_rules WHERE id=$1 AND organization_id=$2 AND environment_id=$3 AND revision=$4 FOR UPDATE", target.id, target.organization, target.environment, target.revision, as: String?)
        changed = c.exec("UPDATE control_alert_rules SET observation=$1::jsonb,observed_at=now() WHERE id=$2 AND organization_id=$3 AND environment_id=$4 AND revision=$5", observation, target.id, target.organization, target.environment, target.revision).rows_affected
        status = JSON.parse(observation)["status"].as_s
        if changed > 0 && prior != status
          c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome,environment_id) VALUES($1,'system:alerts',$2,$3,$4)", target.organization, "alert.observe:#{target.id}", status, target.environment)
        end
      end
    end
  end
end
