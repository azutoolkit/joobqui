# Database Migration Skill

Create and manage database schema for JoobQUI using CQL.

## Usage

```
/database-migration <action> [table_name]
```

## Schema Location

Database schema is defined in `src/config/database.cr`.

## Add New Table

### 1. Update Schema

Edit `src/config/database.cr`:

```crystal
require "pg"
require "cql"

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
    text :description
    boolean :active, default: true
    bigint :account_id
    timestamps
  end
end
```

### 2. Create Model

Create `src/models/new_resource_record.cr`:

```crystal
module JoobQUI
  struct NewResourceRecord
    include CQL::Model(Int64)
    db_context schema: JOOBQ_DB, table: :new_resources

    property id : Int64?
    property name : String
    property description : String?
    property active : Bool = true
    property account_id : Int64?
    property created_at : Time = Time.utc
    property updated_at : Time = Time.utc

    def initialize(@name : String, @account_id : Int64? = nil)
    end

    def validate : Array(String)
      errors = [] of String
      errors << "Name is required" if name.blank?
      errors
    end
  end
end
```

### 3. Apply Migration

Tables are created when the application starts via `JOOBQ_DB.build` in `src/app.cr`.

```bash
crystal build src/app.cr -o bin/joobqui && ./bin/joobqui
```

## Column Types Reference

| CQL Type | PostgreSQL | Crystal Type | Example |
|----------|------------|--------------|---------|
| `primary` | `BIGSERIAL PRIMARY KEY` | `Int64?` | `primary :id, Int64` |
| `varchar` | `VARCHAR(n)` | `String` | `varchar :name, size: 255` |
| `text` | `TEXT` | `String?` | `text :content` |
| `boolean` | `BOOLEAN` | `Bool` | `boolean :active` |
| `integer` | `INTEGER` | `Int32` | `integer :count` |
| `bigint` | `BIGINT` | `Int64` | `bigint :amount` |
| `float` | `REAL` | `Float32` | `float :rate` |
| `double` | `DOUBLE PRECISION` | `Float64` | `double :precise` |
| `timestamps` | Two `TIMESTAMP` columns | `Time` | `timestamps` |

## Column Options

```crystal
# Unique constraint
varchar :email, size: 255, unique: true

# NOT NULL constraint
varchar :name, size: 100, null: false

# Default value
boolean :active, default: true
integer :count, default: 0

# Index
bigint :ref_id, index: true
```

## Relationships

### Foreign Key Pattern

```crystal
table :posts do
  primary :id, Int64
  varchar :title, size: 255
  bigint :account_id  # Foreign key to accounts
  timestamps
end
```

In model:

```crystal
struct PostRecord
  include CQL::Model(Int64)
  db_context schema: JOOBQ_DB, table: :posts

  property id : Int64?
  property title : String
  property account_id : Int64

  def account : AccountRecord?
    AccountRecord.find(account_id)
  end
end
```

## Common Operations

### Create Database

```bash
createdb joobqui_db
```

### Drop Database

```bash
dropdb joobqui_db
```

### Connect to Database

```bash
psql $DATABASE_URL
```

### Check Tables

```sql
\dt                    -- List tables
\d accounts           -- Describe table
SELECT * FROM accounts LIMIT 5;
```

## Manual Migrations

For schema changes to existing tables, use raw SQL:

```crystal
# In a migration script or console
JOOBQ_DB.execute("ALTER TABLE accounts ADD COLUMN phone VARCHAR(20)")
JOOBQ_DB.execute("CREATE INDEX idx_accounts_email ON accounts(email)")
```

## Environment Setup

Ensure `DATABASE_URL` is set:

```bash
# Development (.env)
DATABASE_URL=postgres://postgres:postgres@localhost:5432/joobqui_db

# Production
DATABASE_URL=postgres://user:password@host:5432/joobqui_production
```
