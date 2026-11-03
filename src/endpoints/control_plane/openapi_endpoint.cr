require "sync/mutex"

module JoobQUI::ControlPlane
  DESCRIPTION = "Multi-tenant SaaS control plane API for JoobQ background job queues and joobq-pro workflows."

  def self.openapi_app(version : String = "1.0.0") : Azu::App
    app = Azu::App.new
    configure_auth!(app)
    mount_oauth_endpoints(app)
    app.routes do
      endpoint HealthLiveEndpoint.new("alive")
      endpoint HealthReadyEndpoint.new(nil)
      endpoint MetricsEndpoint.new(nil, "")
      endpoint RootRedirectEndpoint.new("/ui/")
      endpoint OpenApiEndpoint.new(app, version)
      endpoint JobsEndpoint.new(nil)
      endpoint EnvironmentProbeEndpoint.new(nil)
      endpoint EnvironmentCreateEndpoint.new(nil)
      endpoint EnvironmentRotateCredentialsEndpoint.new(nil)
      endpoint EnvironmentRefreshProbeEndpoint.new(nil)
      endpoint ConsoleSessionGetEndpoint.new(nil)
      endpoint ConsoleSessionOpenEndpoint.new(nil, nil)
      endpoint ConsoleSessionCloseEndpoint.new(nil)
      endpoint ConsoleOrganizationsEndpoint.new(nil)
      endpoint ConsoleEnvironmentsEndpoint.new(nil)
      endpoint ConsoleFleetEndpoint.new(nil, nil)
      endpoint TenantOperationsReadEndpoint.new(nil)
      endpoint TenantQueuePauseEndpoint.new(nil)
      endpoint TenantQueueResumeEndpoint.new(nil)
      endpoint TenantSchedulePauseEndpoint.new(nil)
      endpoint TenantScheduleResumeEndpoint.new(nil)
      endpoint TenantOperationsRedriveEndpoint.new(nil)
      endpoint ManagementAccessReadEndpoint.new(nil)
      endpoint ManagementAuditReadEndpoint.new(nil)
      endpoint ManagementSettingsReadEndpoint.new(nil)
      endpoint ManagementSecurityReadEndpoint.new(nil)
      endpoint ManagementAlertsReadEndpoint.new(nil)
      endpoint ManagementAccessSaveEndpoint.new(nil)
      endpoint ManagementAccessRemoveEndpoint.new(nil)
      endpoint ManagementSettingsSaveEndpoint.new(nil)
      endpoint ManagementEnvironmentSettingsEndpoint.new(nil)
      endpoint ManagementTokenCreateEndpoint.new(nil)
      endpoint ManagementTokenRevokeEndpoint.new(nil)
      endpoint ManagementAlertSaveEndpoint.new(nil)
      endpoint ManagementAlertRemoveEndpoint.new(nil)
      endpoint IdentityCapabilitiesEndpoint.new(nil)
      endpoint IdentityOidcStartEndpoint.new(nil)
      endpoint IdentityOidcCallbackEndpoint.new(nil)
      endpoint IdentityRecoveryEndpoint.new(nil)
      endpoint IdentityMfaStatusEndpoint.new(nil)
      endpoint IdentityMfaSetupEndpoint.new(nil)
      endpoint IdentityMfaEnableEndpoint.new(nil, nil)
      endpoint IdentityMfaRecoveryCodesEndpoint.new(nil)
      endpoint IdentityMfaDisableEndpoint.new(nil)
      endpoint IdentityClientsListEndpoint.new(nil, nil)
      endpoint IdentityClientCreateEndpoint.new(nil, nil)
      endpoint IdentityClientRotateEndpoint.new(nil, nil)
      endpoint IdentityClientRevokeEndpoint.new(nil, nil)
      endpoint PasswordLoginEndpoint.new(nil, nil)
      endpoint PasswordLoginMfaEndpoint.new(nil, nil)
      endpoint LicensingSubscriptionEndpoint.new(nil, nil, nil)
      endpoint LicensingCheckoutEndpoint.new(nil, nil, nil)
      endpoint LicensingPortalEndpoint.new(nil, nil, nil)
      endpoint LicensingRegisterDeploymentEndpoint.new(nil, nil, nil)
      endpoint LicensingDisableDeploymentEndpoint.new(nil, nil, nil)
      endpoint LicensingAuthorizationReadEndpoint.new(nil, nil, nil)
      endpoint LicensingAuthorizeEndpoint.new(nil, nil, nil)
      endpoint LicensingStripeWebhookEndpoint.new(nil, nil, nil, nil)
    end
    app
  end

  def self.openapi_document(version : String = "1.0.0") : Azu::OpenAPI::Document
    Azu::OpenAPI.document(
      openapi_app(version),
      Azu::OpenAPI::Info.new("JoobQUI tenant API", version, DESCRIPTION)
    )
  end

  class OpenApiEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/v1/openapi.json"
    require_role :viewer
    require_scopes "console:read"
    summary "OpenAPI 3.1 specification"

    @json : String? = nil
    @lock = Sync::Mutex.new

    def initialize(@app : Azu::App, @version : String = "1.0.0")
    end

    def call : JsonResponse
      body = @lock.synchronize do
        @json ||= ControlPlane.openapi_document(@version).to_json
      end
      JsonResponse.new(body)
    end
  end
end
