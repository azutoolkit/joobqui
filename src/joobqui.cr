require "azu"
require "joobq"
require "joobq_pro"
require "./config/*"
require "./handlers/*"
module JoobQUI
  include Azu
  VERSION = "0.1.0"

  configure do |c|
    c.templates.path = "public/templates"
    c.router.get "/*", Handler::Static.new
  end

  crinja = config.templates.crinja
  unix_to_iso8601 = Crinja.filter({time: nil}) do |time|
    time_unix = arguments["time"].raw.as(Int64)
    Time.unix_ms(time_unix).in(Time::Location.load("America/New_York")).to_s
  end
  crinja.filters["unix_to_iso8601"] = unix_to_iso8601
end

require "./pages/**"
require "./requests/**"
require "./endpoints/**"
