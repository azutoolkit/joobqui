require "azu"
require "cql"
require "./config/*"
require "./channels/*"

module JoobQUI
  include Azu
  VERSION                 = "0.1.0"
  SESSION_WHITELIST_REGEX = %r{^(\/|\/signin.*|\/sessions.*|\/accounts.*|\/accounts\/new|\/accounts\/[0-9]+|\/account|\/assets.*|\/password.*|\/joobq\/health\/check.*|\/error.*|\/pricing.*|\/terms|\/privacy|\/eula|\/webhooks\/stripe)$}

  # Configurable timezone via environment variable (default: UTC)
  DISPLAY_TIMEZONE = Time::Location.load(ENV["JOOBQUI_TIMEZONE"]? || "UTC")

  def self.session
    ::Session.session
  end

  configure do |c|
    c.templates.path = "public/templates"
    c.router.get "/*", Handler::Static.new
    c.router.ws "/joobq/logs", LogChannel
  end

  crinja = config.templates.crinja
  unix_to_iso8601 = Crinja.filter({time: nil}) do |time|
    # Safe type coercion with fallback to current time
    time_unix = arguments["time"].raw.as?(Int64) || Time.utc.to_unix_ms
    Time.unix_ms(time_unix).in(DISPLAY_TIMEZONE).to_s
  end

  account_gravatar = Crinja.filter({size: 64}) do |time|
    # Safe type coercion with fallback to default size
    size = arguments["size"].raw.as?(Int32) || 64
    ::Session.session.current_session.gravatar_url(size)
  end

  account_username = Crinja.filter({default: "Guest"}) do |time|
    # Safe type coercion with fallback to "Guest"
    default_name = arguments["default"].raw.as?(String) || "Guest"
    ::Session.session.current_session.username || default_name
  end

  account_email = Crinja.filter() do |time|
    ::Session.session.current_session.email
  end

  crinja.filters["unix_to_iso8601"] = unix_to_iso8601
  crinja.filters["account_gravatar"] = account_gravatar
  crinja.filters["account_username"] = account_username
  crinja.filters["account_email"] = account_email
end

require "./handlers/**"
require "./utils/**"
require "./requests/**"
require "./responses/**"
require "./models/**"
require "./repositories/**"
require "./services/**"
require "./pages/**"
require "./endpoints/**"
