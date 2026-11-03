require "azu"
require "json"
require "uuid"

module JoobQUI::ControlPlane
  module Views
    struct EmptyObject
      include JSON::Serializable

      def initialize
      end
    end

    struct Ok
      include JSON::Serializable

      getter ok : Bool = true

      def initialize(@ok : Bool = true)
      end
    end

    struct HealthStatus
      include JSON::Serializable

      getter status : String

      def initialize(@status : String)
      end
    end

    struct CapabilitiesSso
      include JSON::Serializable

      getter enabled : Bool
      getter name : String
      getter only : Bool

      def initialize(@enabled : Bool, @name : String = "Single sign-on", @only : Bool = false)
      end
    end

    struct Capabilities
      include JSON::Serializable

      getter sign_up : String
      getter sso : CapabilitiesSso
      getter recovery : Bool
      getter mfa : Bool
      getter access_credential_login : Bool

      def initialize(
        @sign_up : String,
        @sso : CapabilitiesSso,
        @recovery : Bool,
        @mfa : Bool,
        @access_credential_login : Bool,
      )
      end
    end

    struct ClientItem
      include JSON::Serializable

      getter id : UUID
      getter name : String
      getter account_id : Int64?
      getter environment_id : UUID?
      getter scopes : String
      getter revision : Int64
      getter revoked_at : Time?

      def initialize(
        @id : UUID,
        @name : String,
        @account_id : Int64?,
        @environment_id : UUID?,
        @scopes : String,
        @revision : Int64,
        @revoked_at : Time?,
      )
      end
    end

    struct ClientList
      include JSON::Serializable

      getter clients : Array(ClientItem)

      def initialize(@clients : Array(ClientItem))
      end
    end

    struct ClientCreated
      include JSON::Serializable

      getter client_id : UUID
      getter client_secret : String
      getter scopes : String
      getter token_url : String

      def initialize(
        @client_id : UUID,
        @client_secret : String,
        @scopes : String,
        @token_url : String,
      )
      end
    end

    struct ClientRotated
      include JSON::Serializable

      getter client_id : UUID
      getter client_secret : String

      def initialize(@client_id : UUID, @client_secret : String)
      end
    end

    struct LicensingDeploymentSummary
      include JSON::Serializable

      getter id : UUID
      getter origin : String
      getter disabled : Bool

      def initialize(@id : UUID, @origin : String, @disabled : Bool)
      end
    end

    struct LicensingStatus
      include JSON::Serializable

      getter eligible : Bool
      getter status : String
      getter deployments : Array(LicensingDeploymentSummary)

      def initialize(
        @eligible : Bool,
        @status : String,
        @deployments : Array(LicensingDeploymentSummary),
      )
      end
    end

    struct LicensingUrl
      include JSON::Serializable

      getter url : String

      def initialize(@url : String)
      end
    end

    struct LicensingRegistered
      include JSON::Serializable

      getter deployment_id : UUID
      getter organization_id : UUID
      getter client_secret : String
      getter callback_uri : String

      def initialize(
        @deployment_id : UUID,
        @organization_id : UUID,
        @client_secret : String,
        @callback_uri : String,
      )
      end
    end

    struct LicensingAuthorization
      include JSON::Serializable

      getter deployment_id : UUID
      getter origin : String
      getter callback_uri : String
      getter eligible : Bool

      def initialize(
        @deployment_id : UUID,
        @origin : String,
        @callback_uri : String,
        @eligible : Bool,
      )
      end
    end

    struct LicensingRedirect
      include JSON::Serializable

      getter redirect_uri : String

      def initialize(@redirect_uri : String)
      end
    end
  end

  struct JsonResponse
    include Azu::Response

    getter body : String
    getter status : Int32
    getter content_type : String
    getter headers : Hash(String, String)?

    def initialize(
      @body : String = "{}",
      @status : Int32 = 200,
      @content_type : String = "application/json",
      @headers : Hash(String, String)? = nil,
    )
    end

    def initialize(
      value : JSON::Serializable | JSON::Any,
      @status : Int32 = 200,
      @content_type : String = "application/json",
      @headers : Hash(String, String)? = nil,
    )
      @body = value.to_json
    end

    def self.empty(status : Int32 = 200) : self
      new(Views::EmptyObject.new, status: status)
    end

    def self.redirect(location : String, status : Int32 = 303, headers : Hash(String, String)? = nil) : self
      merged = {"Location" => location}
      headers.try &.each { |k, v| merged[k] = v }
      new("", status: status, content_type: "", headers: merged)
    end

    def render : String
      @body
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = @status
      context.response.headers["Cache-Control"] ||= "no-store"
      @headers.try &.each do |k, v|
        context.response.headers[k] = v
      end
      if @status == 302 || @status == 303
        return
      end
      context.response.content_type = @content_type unless @content_type.empty?
      context.response << @body unless context.request.method == "HEAD"
    end
  end
end
