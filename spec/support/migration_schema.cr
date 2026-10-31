# Isolate migration fixtures without requiring CREATEDB or touching app tables.
module MigrationSchemaFixture
  def self.with_connection(connection : DB::Connection, &)
    name = "cql_check_#{Random::Secure.hex(6)}"
    previous = connection.query_one("SHOW search_path", as: String)
    connection.exec("CREATE SCHEMA #{name}")
    begin
      connection.exec("SELECT set_config('search_path',$1,false)", name)
      yield connection
    ensure
      connection.exec("SELECT set_config('search_path',$1,false)", previous)
      connection.exec("DROP SCHEMA #{name} CASCADE")
    end
  end
end
