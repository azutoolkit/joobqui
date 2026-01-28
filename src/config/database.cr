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

  table :subscriptions do
    primary :id, Int64
    bigint :account_id, index: true
    varchar :stripe_customer_id, size: 255
    varchar :stripe_subscription_id, size: 255, null: true
    varchar :stripe_price_id, size: 255, null: true
    varchar :plan, size: 50, default: "free"
    varchar :status, size: 50, default: "active"
    timestamp :current_period_start, null: true
    timestamp :current_period_end, null: true
    timestamp :trial_ends_at, null: true
    boolean :is_beta, default: false
    text :beta_notes, null: true
    timestamps
  end

  table :feedback do
    primary :id, Int64
    bigint :account_id, index: true
    varchar :category, size: 50
    text :message
    varchar :status, size: 50, default: "new"
    timestamps
  end
end
