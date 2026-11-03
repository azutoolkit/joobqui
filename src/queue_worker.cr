require "./services/base_service"
require "./services/email_service"
require "../config/initializers/joobq"

# JoobQ starts its worker loop during configuration when --worker is present.
STDERR.puts "Usage: joobqui-worker --worker"
exit 1
