require "../../../config/initializers/database"
require "./tenancy"

module JoobQUI::ControlPlane
  class PostgresReadiness < JoobQPro::Tenancy::Readiness
    def initialize(@db : DB::Database); end

    def ready? : Bool
      Migrations.ready?(@db)
    rescue
      false
    end
  end
end
