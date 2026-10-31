require "./onboarding"
require "./postgres"

module JoobQUI::ControlPlane
  class PostgresEnvironmentRegistration < EnvironmentRegistration
    def initialize(@db : DB::Database, @box : SecretBox); end

    def create_verified(organization_id : UUID, slug : String, name : String, credentials : String, summary : String) : T::Environment
      scope = T::Scope.new(organization_id, UUID.random)
      @db.query_one("INSERT INTO environments(id,organization_id,slug,name,sealed_credentials,status,probe_summary) VALUES ($1,$2,$3,$4,$5,'connected',$6::jsonb) ON CONFLICT (organization_id,slug) DO NOTHING RETURNING #{PostgresEnvironments::COLUMNS}", scope.environment_id, organization_id, slug, name, @box.seal(credentials, scope), summary) { |r| decode(r) }
    rescue DB::NoResultsError
      raise T::Conflict.new("Environment already exists")
    end

    def rotate_verified(scope : T::Scope, credentials : String, revision : Int64, summary : String) : T::Environment
      @db.query_one?("UPDATE environments SET sealed_credentials=$1, credential_revision=credential_revision+1, status='connected', probe_summary=$2::jsonb, updated_at=now() WHERE organization_id=$3 AND id=$4 AND credential_revision=$5 RETURNING #{PostgresEnvironments::COLUMNS}", @box.seal(credentials, scope), summary, scope.organization_id, scope.environment_id, revision) { |r| decode(r) } || raise T::Conflict.new("Environment revision changed")
    end

    def observe(scope : T::Scope, revision : Int64, status : String, summary : String) : Bool
      @db.exec("UPDATE environments SET status=$1,probe_summary=$2::jsonb,updated_at=now() WHERE organization_id=$3 AND id=$4 AND credential_revision=$5", status, summary, scope.organization_id, scope.environment_id, revision).rows_affected == 1
    end

    private def decode(r : DB::ResultSet) : T::Environment
      T::Environment.new(r.read(UUID), r.read(UUID), r.read(String), r.read(String), r.read(String), r.read(Int64), r.read(String), r.read(String))
    end
  end
end

module JoobQUI::ControlPlane
  class PostgresConnectionMetrics < MetricsSource
    def initialize(@db : DB::Database, @telemetry : RedisTelemetry); end

    def render : String
      rows = @db.query_all("SELECT status,count(*) FROM environments GROUP BY status", as: {String, Int64})
      counts = rows.to_h
      String.build do |io|
        io << @telemetry.render
        io << "# TYPE joobqui_environments gauge\n"
        %w[pending connected disconnected disabled].each { |status| io << "joobqui_environments{status=\"#{status}\"} #{counts[status]? || 0}\n" }
      end
    end
  end
end
