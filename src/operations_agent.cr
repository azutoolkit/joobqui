# Private operational runtime. No browser login, static console, or license gate.
%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SECRETS_KEY].each do |name|
  if file = ENV["#{name}_FILE"]?
    abort "Set either #{name} or #{name}_FILE" if ENV.has_key?(name)
    begin
      ENV[name] = File.read(file).strip
      ENV.delete("#{name}_FILE")
    rescue IO::Error
      abort "Cannot read #{name}_FILE"
    end
  end
end
require "./joobqui"
require "./config/api"
require "./operations/agent"
require "./licensing/legacy"

org = UUID.new(ENV["JOOBQUI_OPERATIONS_ORGANIZATION_ID"])
env = UUID.new(ENV["JOOBQUI_OPERATIONS_ENVIRONMENT_ID"])
secret = File.read(ENV["JOOBQUI_OPERATIONS_SECRET_FILE"]).strip
JoobQUI.boot_checks!
JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }
auth = JoobQUI::Operations::Authenticator.new
api = JoobQUI.api_server(auth, shared_saas_identity: true).start
stack = JoobQUI.handler_stack(api)
stack[1] = JoobQUI::Licensing::SafeRequestLog.new
stack.insert(0, JoobQUI::Operations::Gate.new(JoobQUI::Operations::Grants.new(secret), org, env))
JoobQUI.start stack
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { api.stop }))
