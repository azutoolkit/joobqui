require "azu"
require "./config/**"

module JoobQUI
  include Azu

  VERSION = "0.1.0"

  configure do |c|
    c.templates.path = "public/templates"
    c.router.ws "/spark", Spark
    c.router.get "/*", Handler::Static.new
  end

  spawn do
    JoobQ.forge
  end
end

require "./jobs/**"
require "./pages/**"
require "./endpoints/**"
