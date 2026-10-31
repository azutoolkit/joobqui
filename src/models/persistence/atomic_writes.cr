require "cql"

module JoobQUI
  # Compound predicates beyond CQL 1.0.2's equality-only update_by/delete_by!.
  # Set-based writes for ActiveRecord models. Unlike a read followed by save or
  # QueryBuilder#delete_all's ID lookup, the predicate and write execute in one
  # statement on the model's schema (and its current transaction connection).
  # These intentionally skip callbacks/validations and automatic timestamps;
  # callers supply exactly the columns to change. Both methods require a filter
  # and return the number of matched rows, including zero for a lost race.
  module AtomicWrites
    macro included
      def self.update_where(**attributes, &) : Int64
        raise ArgumentError.new("No attributes to update") if attributes.empty?
        columns = cql_columns
        condition = with columns yield columns
        CQL::Update.new(schema).table(table).set(**attributes).where { condition }.commit.rows_affected
      end

      def self.delete_where(&) : Int64
        columns = cql_columns
        condition = with columns yield columns
        CQL::Delete.new(schema).from(table).where { condition }.commit.rows_affected
      end
    end
  end
end
