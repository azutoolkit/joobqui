# 1. Standard Library & Shards
require "crypto/bcrypt/password"
require "db"
require "digest/sha256"
require "http/cookie"
require "io/console"
require "openssl"
require "random/secure"
require "redis"
require "sync/mutex"
require "uri"
require "uuid"
require "authly"
require "azu"
require "azu/dev"
require "cql"
require "joobq"
require "joobq_pro"
require "session"

# 2. Core Services & Schedules
require "./version"
require "./services/schedules"
require "./services/api"
require "./workflows/smoke_test"
require "./workflows/frontend_e2e"

# 3. Configuration & Initializers
require "./initializers/secret_check"
require "./initializers/secret_files"
require "./initializers/cookies"
require "./initializers/azu"
require "./initializers/boot"
require "./initializers/boot_checks"
require "./db/identity_schema"
require "./db/control_plane_schema"
require "../db/migrations/*"
require "../db/migrations/control_plane/*"
require "./initializers/database"
require "./jobs/*"
require "./initializers/redis/config"
require "./initializers/redis/store"
require "./initializers/payload_keys"
require "./initializers/joobq"
require "./initializers/shutdown"
require "./initializers/api"

# 4. Database Schema & CQL ActiveRecord Models
require "./db/schema"

module JoobQUI
  include Azu

  # What anyone may reach without signing in: the console, its API and `/metrics` (which authenticate themselves), the
  # redirects into the console, and the health check JoobQ serves for Fly. Everything else needs a session.
  SESSION_WHITELIST_REGEX = %r{^(\/|\/documentation|\/accounts\/new|\/joobq\/health\/check.*|\/healthz|\/readyz|\/metrics|\/api\/v1(\/.*)?|\/ui(\/.*)?)$}

  def self.session
    ::Session.session
  end

  # Azu answers an error with `error.html` from here when the caller accepts HTML (API clients get JSON).
  configure do |c|
    c.templates.path = "public/templates"
  end
end

require "./models/user_session"
require "./initializers/session"
require "./models/persistence/*"
require "./models/control_plane"
require "./models/account_record"
require "./models/audit_event_record"
require "./models/mfa_recovery_code_record"
require "./models/notification_channel_record"
require "./models/token_record"
require "./models/setting_record"
require "./models/worker_join_token_record"
require "./services/settings/pg_store"
require "./services/settings/server"
require "./models/identity/authly_request_replay_record"

# 5. Utilities & Domain Services
require "./utils/**"
require "./services/*"
require "./services/identity/settings"
require "./services/identity/stores"
require "./services/identity/clients"
require "./initializers/authly"
require "./responses/control_plane/json_response"
require "./endpoints/identity/oauth_endpoints"
require "./services/identity/runtime"

# 6. HTTP Handlers, Web Endpoints & CLI
require "./handlers/*"
require "./endpoints/web/*"
require "./cli/keyspace_migrate"
require "./cli/self_hosted_cli"
