# Private operational runtime. No browser login, static console, or license gate.
require "./config/secret_files"
JoobQUI::SecretFiles.load(%w[DATABASE_URL SESSION_SECRET REDIS_URL JOOBQUI_SECRETS_KEY]).try { |problem| abort problem }
require "./joobqui"
require "./config/api"
require "./services/operations/agent"
require "./services/operations/authly_grant"
require "./services/licensing/legacy"

org = UUID.new(ENV["JOOBQUI_OPERATIONS_ORGANIZATION_ID"])
env = UUID.new(ENV["JOOBQUI_OPERATIONS_ENVIRONMENT_ID"])
secret = ENV["JOOBQUI_OPERATIONS_SECRET_FILE"]?.try { |file| File.read(file).strip } || ""
JoobQUI.boot_checks!
JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }
auth = JoobQUI::Operations::Authenticator.new
api = JoobQUI.api_server(auth, shared_saas_identity: true).start
identity_db = nil.as(DB::Database?)
grants = if JoobQUI::Identity::Settings.enabled?
           settings = JoobQUI::Identity::Settings.new(signing: false)
           identity_db = DB.open(JoobQUI.database_url)
           old = settings.mode == "dual" ? JoobQUI::Operations::Grants.new(secret) : nil
           JoobQUI::Operations::AuthlyGrants.new(identity_db.not_nil!, settings, legacy: old)
         else
           JoobQUI::Operations::Grants.new(secret)
         end
stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Licensing::SafeRequestLog.new,
  outermost: JoobQUI::Operations::Gate.new(grants, org, env))
JoobQUI.start stack
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { api.stop }))

identity_db.try(&.close)
