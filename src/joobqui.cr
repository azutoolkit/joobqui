require "azu"
require "cql"
require "joobq"
require "joobq_pro"
require "../config/initializers/secret_check"
require "../config/initializers/secret_files"
require "../config/initializers/azu"
require "../config/initializers/boot"
require "../config/initializers/boot_checks"
require "../config/initializers/database"
require "../config/initializers/joobq"
require "../config/initializers/payload_keys"
require "../config/initializers/shutdown"
require "../config/initializers/api"

# The development dashboard and performance monitor live behind azu/dev (needs azu >= 0.5.118).
require "azu/dev"
# Open the self-hosted pool after the shared database configuration.
require "./db/schema"

module JoobQUI
  include Azu
  VERSION = "0.1.0"

  # What anyone may reach without signing in: the console, its API and `/metrics` (which authenticate themselves), the two
  # redirects into the console, and the health check JoobQ serves for Fly. Everything else needs a session.
  SESSION_WHITELIST_REGEX = %r{^(\/|\/accounts\/new|\/joobq\/health\/check.*|\/metrics|\/api\/v1(\/.*)?|\/ui(\/.*)?)$}

  def self.session
    ::Session.session
  end

  # Azu answers an error with `error.html` from here when the caller accepts HTML (API clients get JSON).
  configure do |c|
    c.templates.path = "public/templates"
  end
end

require "../config/initializers/session"
require "./handlers/*"
require "./utils/**"
require "./models/persistence/*"
require "./models/account_record"
require "./models/audit_event_record"
require "./models/mfa_recovery_code_record"
require "./models/notification_channel_record"
require "./models/token_record"
require "./models/identity/authly_request_replay_record"
require "./models/user_session"
require "./services/*"
require "./endpoints/web/*"
