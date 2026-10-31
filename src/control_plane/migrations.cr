require "../db/control_plane_migrations"
require "./tenancy"

module JoobQUI::ControlPlane
  class PostgresReadiness < JoobQPro::Tenancy::Readiness
    def initialize(@db : DB::Database); end

    def ready? : Bool
      Migrations.ready?(@db)
    end
  end
end
