require "authly"
require "../../src/services/identity/settings"

module Authly
  class JWTTokenGenerator
    def store_token_metadata(jti : String, client_id : String, scope : String, sub : String, expires_at : Time, cert_thumbprint : String? = nil)
      @config.token_store.store(jti, {
        "cid"        => client_id,
        "scope"      => scope,
        "sub"        => sub,
        "exp"        => expires_at.to_unix,
        "token_type" => "access_token",
      } of String => String | Int64 | Float64 | Bool)
    end
  end

  class ClientCredentials
    def authorized? : Bool
      raise Error.invalid_scope if @scope.blank?
      raise Error.unauthorized_client unless client_authorized?
      raise Error.unauthorized_client unless grant_type_authorized?
      true
    end
  end
end

module JoobQUI::Identity
  module AuthlyInitializer
    def self.configure(settings : Settings = Settings.current_or_default,
                       token_store : Authly::TokenStore? = nil,
                       state_store : Authly::StateStore? = nil,
                       clients : Authly::AuthorizableClient? = nil,
                       owners : Authly::AuthorizableOwner? = nil,
                       userinfo : (String -> Hash(String, JSON::Any))? = nil,
                       issuance_options : (String, String -> Authly::IssuanceOptions)? = nil) : Authly::Configuration
      Authly.configure do |config|
        settings.configure(config)
        config.token_store = token_store if token_store
        config.state_store = state_store if state_store
        config.clients = clients if clients
        config.owners = owners if owners
        config.userinfo = userinfo if userinfo
        config.issuance_options = issuance_options if issuance_options
      end
      Authly.config
    end
  end
end
