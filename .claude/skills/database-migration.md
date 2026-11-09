# Database Migration Skill

Change the PostgreSQL schema of JoobQUI. PostgreSQL holds `accounts` (the one CQL model), `tokens`, `audit_events`, `notification_channels`, `mfa_recovery_codes` and `joobqui_migrations`; jobs, queues, workflows, session revocations, invites, throttles and schedule state are in Redis.

## Usage

```
/database-migration <action> [table_name]
```

## Schema Location

The `accounts` table is defined in `src/initializers/database.cr` (`JOOBQ_DB`). Only `accounts` is defined there (the model needs it before the first migration); `notification_channels`, `audit_events`, `tokens` and `mfa_recovery_codes` are created by migrations in `src/migrations`, so a new install and an upgraded database get identical definitions (the schema DSL has no `TIMESTAMPTZ DEFAULT now()`, no foreign keys and no index names). The `subscriptions` and `feedback` tables of the old app are no longer in it; databases that already have them keep them, and nothing reads them.

## How Tables Get Created

`src/app.cr` calls `JoobQUI.migrate!` at start (before the server or a command-line task): under the migrations' advisory lock, `JOOBQ_DB.build` runs `CREATE TABLE IF NOT EXISTS` for each table in the schema (it creates what is missing and never alters an existing table), and then the pending migrations are applied; while PostgreSQL does not answer, the start retries for `JOOBQUI_BOOT_WAIT_SECONDS` (60) and then exits 1. The database itself must already exist (`createdb joobqui_db`). Queue workers (`--worker`) do neither.

## Add New Table

A new table other than `accounts` is a migration (`CREATE TABLE IF NOT EXISTS ...` in `src/migrations`, like `create_tokens`), not an entry in the schema below; the schema block only illustrates the DSL for a table the model must have before the first migration runs.

### 1. Update Schema

Edit `src/initializers/database.cr`:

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

Start the application (or run a command-line task such as `bin/joobqui-selfhosted invites:create`): `JoobQUI.migrate!` creates the new table. A table nothing else writes needs no migration; a table that has to be filled or an existing table that changes does (below).

## Column Methods

The schema DSL (`lib/cql/src/table.cr`) has `primary`, `integer`, `bigint`, `float`, `double`, `text`, `varchar`, `boolean`, `timestamp` and `timestamps`, with the options `null:`, `default:`, `unique:`, `index:` (and `size:` on `varchar` and `text`).

```crystal
varchar :email, size: 255, unique: true   # unique constraint
varchar :name, size: 100, null: false     # NOT NULL
boolean :active, default: true            # default value
bigint :ref_id, index: true               # index
```

## Changing an Existing Table: a Migration

`JOOBQ_DB.build` does not alter a table that exists. For a new column, a changed type or an index on one, add a migration, a file `src/migrations/<YYYYMMDDNNNNNN>_<what>.cr` (the version is the leading number, later than every existing one: look at `ls src/migrations`):

```crystal
module JoobQUI::Migrations
  # Why this change, in a sentence. For a column of `accounts`, `config/database.cr` has it for the model.
  register(20261101001001_i64, "add_phone_to_accounts", [
    "ALTER TABLE accounts ADD COLUMN IF NOT EXISTS phone VARCHAR(20)",
  ])
end
```

`src/joobqui.cr` requires `./migrations/*`, so the file is picked up. At start the pending migrations run in version order, all in one transaction under a PostgreSQL advisory lock (two instances starting together cannot both run them; a failing one rolls everything back and stops the start), and each applied version is recorded in `joobqui_migrations`.

Rules:
- Idempotent SQL (`ADD COLUMN IF NOT EXISTS`, `CREATE INDEX IF NOT EXISTS`): a database restored from an older dump, or one built by `JOOBQ_DB.build` from the new schema, must pass through it unharmed
- For `accounts`, put the same column in the table definition in `src/initializers/database.cr` and the model; any other table is changed by migrations alone
- Never edit a migration that has shipped; add another
- No down migrations: rolling back means restoring a dump (`OPERATIONS.md`)
- Data fixes belong in the migration too (see `20261023000001_add_role_to_accounts.cr` and `..004002_tokens_creator_and_unique_names.cr`); write the SQL so a row that already satisfies it is left alone
- A spec in the style of `spec/services/migrations_spec.cr` (run the SQL twice on a scratch table and check the result)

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

`DATABASE_URL` must be set to start the application or run the specs (`ENV["DATABASE_URL"]` is read when the schema is defined; `SESSION_SECRET` is needed too):

```bash
export DATABASE_URL=postgres://postgres@localhost:5432/joobqui_dev
```

`crystal spec` writes to the database `DATABASE_URL` names (`spec/services/*_spec.cr` build the tables and apply the migrations there): use a throwaway database.
