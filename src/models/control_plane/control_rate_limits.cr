require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct ControlRateLimit
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :control_rate_limits, primary_key: :bucket
    include Persistence

    struct Columns
      def bucket
        id
      end
    end

    def bucket : String
      id!
    end

    # One atomic upsert, using the database clock across all replicas.
    def self.allow?(db : DB::Database, bucket : String, limit : Int32, seconds : Int32) : Bool
      db.query_one("INSERT INTO control_rate_limits(bucket,starts_at,requests) VALUES ($1,now(),1) ON CONFLICT (bucket) DO UPDATE SET starts_at=CASE WHEN control_rate_limits.starts_at<=now()-($2 * interval '1 second') THEN now() ELSE control_rate_limits.starts_at END, requests=CASE WHEN control_rate_limits.starts_at<=now()-($2 * interval '1 second') THEN 1 ELSE control_rate_limits.requests+1 END RETURNING requests <= $3", bucket, seconds, limit, as: Bool)
    end

    getter starts_at : Time
    getter requests : Int64
  end
end
