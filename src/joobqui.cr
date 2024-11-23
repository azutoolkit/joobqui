require "azu"
require "joobq"

module JoobQUI
  include Azu
  VERSION = "0.1.0"

  configure do |c|
    c.templates.path = "public/templates"
    c.router.get "/*", Handler::Static.new
  end
end

require "./pages/**"
require "./endpoints/**"
