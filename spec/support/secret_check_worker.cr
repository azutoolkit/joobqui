# The session-secret check exactly as the entry points run it at start-up (spec/config_spec.cr runs this program).
require "../../src/initializers/secret_check"
puts "started"
