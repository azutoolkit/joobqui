require "cql"
require "uuid"

# CQL 1.0.2 supports UUID model fields but omits UUID from its DDL type map.
# Keep UUID declarations native in schemas/migrations without changing the shard.
enum CQL::Adapter
  def sql_type(type : UUID.class) : String
    return "UUID" if postgres_compatible?
    raise CQL::Error.new("JoobQUI UUID migrations require PostgreSQL")
  end
end
