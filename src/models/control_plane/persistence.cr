module JoobQUI::ControlPlane::Records
  # Match PostgreSQL now() for security expirations and verification timestamps,
  # including its transaction-start semantics on a borrowed connection.
  def self.database_time(db : DB::Database | DB::Connection) : Time
    db.query_one("SELECT now()", as: Time)
  end
end
