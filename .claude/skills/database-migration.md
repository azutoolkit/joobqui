# Database Migration Skill

Change the PostgreSQL schema of JoobQUI with CQL. PostgreSQL holds one table, `accounts`; jobs, queues, workflows, session revocations and invites are in Redis.

## Usage

```
/database-migration <action> [table_name]
```

## Schema Location

The schema is defined in `src/config/database.cr` (`JOOBQ_DB`). The `subscriptions` and `feedback` tables of the old app are no longer in it; databases that already have them keep them, and nothing reads them.

## How Tables Get Created

`src/app.cr` calls `JOOBQ_DB.build` at start (before the server or a command-line task). It runs `CREATE TABLE IF NOT EXISTS` for each table in the schema: it creates what is missing and never alters an existing table. The database itself must already exist (`createdb joobqui_db`).

## Add New Table

### 1. Update Schema

Edit `src/config/database.cr`:

```crystal
JOOBQ_DB = CQL::Schema.define(
  :joobqui_db,
  adapter: CQL::Adapter::Postgres,
  uri: ENV["DATABASE_URL"],
) do
  table :accounts do
    primary :id, Int64
    varchar :email, size: 255, unique: true
    varchar :password_hash, size: 255
    varchar :username, size: 100
    boolean :active, default: false
    timestamps
  end

  # Add new table here
  table :new_resources do
    primary :id, Int64
    varchar :name, size: 255
    boolean :active, default: true
    bigint :account_id
    timestamps
  end
end
```

### 2. Create Model

Create `src/models/new_resource_record.cr`. Models are **structs** (see `src/models/account_record.cr` and `.claude/rules/model-repository-patterns.mdc`):

```crystal
module JoobQUI
  struct NewResourceRecord
    include CQL::Model(Int64)
    db_context schema: JOOBQ_DB, table: :new_resources

    property id : Int64?
    property name : String
    property active : Bool = true
    property account_id : Int64?
    property created_at : Time = Time.utc
    property updated_at : Time = Time.utc

    def initialize(@name : String, @account_id : Int64? = nil)
    end
  end
end
```

`src/models/**` is required by `src/joobqui.cr`.

### 3. Apply

Start the application (or run a command-line task such as `bin/joobqui invites:create`): `JOOBQ_DB.build` creates the new table.

## Column Methods

The schema DSL (`lib/cql/src/table.cr`) has `primary`, `integer`, `bigint`, `float`, `double`, `text`, `varchar`, `boolean`, `timestamp` and `timestamps`, with the options `null:`, `default:`, `unique:`, `index:` (and `size:` on `varchar` and `text`).

```crystal
varchar :email, size: 255, unique: true   # unique constraint
varchar :name, size: 100, null: false     # NOT NULL
boolean :active, default: true            # default value
bigint :ref_id, index: true               # index
```

## Changing an Existing Table

`JOOBQ_DB.build` does not migrate. For a new column, a changed type or an index on a table that exists, run SQL against the database yourself, on every environment:

```bash
psql "$DATABASE_URL" -c 'ALTER TABLE accounts ADD COLUMN phone VARCHAR(20)'
```

Update the schema in `src/config/database.cr` and the model to match, so fresh databases get the same shape. There is no migration tool in this repository.

## Common Operations

```bash
createdb joobqui_db          # create the database
dropdb joobqui_db            # drop it (destructive)
psql $DATABASE_URL           # connect
```

```sql
\dt                           -- list tables
\d accounts                   -- describe table
SELECT id, email, active FROM accounts LIMIT 5;
```

## Environment Setup

`DATABASE_URL` must be set to start the application or run the specs (`ENV["DATABASE_URL"]` is read when the schema is defined):

```bash
export DATABASE_URL=postgres://postgres@localhost:5432/joobqui_dev
```

`crystal spec` writes to the database `DATABASE_URL` names (`spec/services/account_service_spec.cr` builds the tables there): use a throwaway database.
