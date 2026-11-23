require "sync/mutex"

module JoobQUI::ControlPlane
  DESCRIPTION = "Control Plane License & Deployment Portal API for JoobQUI self-hosted instances."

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
      endpoint ConsoleSessionGetEndpoint.new(nil)
      endpoint ConsoleSessionOpenEndpoint.new(nil, nil)
      endpoint ConsoleSessionCloseEndpoint.new(nil)
      endpoint ConsoleOrganizationsEndpoint.new(nil)
      endpoint ManagementAccessReadEndpoint.new(nil)
      endpoint ManagementAuditReadEndpoint.new(nil)
      endpoint ManagementSettingsReadEndpoint.new(nil)
      endpoint ManagementSecurityReadEndpoint.new(nil)
      endpoint ManagementAccessSaveEndpoint.new(nil)
      endpoint ManagementInvitationsReadEndpoint.new(nil)
      endpoint ManagementInvitationRevokeEndpoint.new(nil)
      endpoint InvitationPreviewEndpoint.new(nil, nil)
      endpoint InvitationAcceptEndpoint.new(nil, nil)
      endpoint ManagementAccessRemoveEndpoint.new(nil)
      endpoint ManagementSettingsSaveEndpoint.new(nil)
      endpoint ManagementTokenCreateEndpoint.new(nil)
      endpoint ManagementTokenRevokeEndpoint.new(nil)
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
      endpoint CustomerSignUpEndpoint.new(nil)
      endpoint PasswordLoginEndpoint.new(nil)
      endpoint PasswordLoginMfaEndpoint.new(nil, nil)
      endpoint LicensingSubscriptionEndpoint.new(nil, nil, nil)
      endpoint LicensingCheckoutEndpoint.new(nil, nil, nil)
      endpoint LicensingPortalEndpoint.new(nil, nil, nil)
      endpoint LicensingRegisterDeploymentEndpoint.new(nil, nil, nil)
      endpoint LicensingHeartbeatEndpoint.new(nil, nil, nil)
      endpoint LicensingRotateDeploymentEndpoint.new(nil, nil, nil)
      endpoint LicensingDisableDeploymentEndpoint.new(nil, nil, nil)
      endpoint LicensingAuthorizationReadEndpoint.new(nil, nil, nil)
      endpoint LicensingAuthorizeEndpoint.new(nil, nil, nil)
      endpoint LicensingDeviceAuthorizeEndpoint.new(nil, nil)
      endpoint LicensingDeviceTokenEndpoint.new(nil, nil, nil)
      endpoint LicensingDeviceReadEndpoint.new(nil, nil, nil)
      endpoint LicensingDeviceApproveEndpoint.new(nil, nil, nil)
      endpoint LicensingDeviceDenyEndpoint.new(nil, nil, nil)
      endpoint LicensingEnrollmentTokensEndpoint.new(nil, nil, nil)
      endpoint LicensingEnrollmentTokenCreateEndpoint.new(nil, nil, nil)
      endpoint LicensingEnrollmentTokenRevokeEndpoint.new(nil, nil, nil)
      endpoint LicensingTokenEnrollEndpoint.new(nil, nil, nil)
      endpoint LicensingSelfDisableEndpoint.new(nil, nil)
      endpoint LicensingStripeWebhookEndpoint.new(nil, nil, nil, nil)
      endpoint LicensingProTokenEndpoint.new(nil)
      endpoint PlatformOrganizationsEndpoint.new(nil)
      endpoint PlatformLicenseOverrideEndpoint.new(nil)
      endpoint PlatformDeploymentsEndpoint.new(nil)
      endpoint PlatformDeploymentDisableEndpoint.new(nil)
      endpoint PlatformDeploymentEnableEndpoint.new(nil)
      endpoint PlatformProKeyTtlEndpoint.new(nil)
      endpoint PlatformProRevokeEndpoint.new(nil)
      endpoint PlatformProRestoreEndpoint.new(nil)
      endpoint PlatformProUsageEndpoint.new(nil)
      endpoint PlatformInstanceLimitEndpoint.new(nil)
    end
    app
  end

  def self.openapi_document(version : String = "1.0.0") : Azu::OpenAPI::Document
    Azu::OpenAPI.document(
      openapi_app(version),
      Azu::OpenAPI::Info.new("JoobQUI Control Plane API", version, DESCRIPTION)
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
