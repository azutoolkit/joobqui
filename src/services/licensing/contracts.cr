require "azu"
require "uuid"
require "uri"
require "random/secure"
require "json"

module JoobQUI::Licensing
  class Failure < Exception
    getter http_status : Int32
    getter code : String

    def initialize(@http_status : Int32, @code : String)
      super(@code)
    end
  end

  record Actor, organization_id : UUID, account_id : Int64, role : String, restricted : Bool = false
  record Subscription, customer_id : String, subscription_id : String, state : String, paid_until : Time, eligible : Bool
  record Deployment, id : UUID, organization_id : UUID, origin : String, disabled : Bool = false do
    def callback : String
      "#{origin}/api/v1/saas/callback"
    end
  end

  struct Identity
    include JSON::Serializable
    getter subject : String
    getter organization_id : UUID
    getter deployment_id : UUID
    getter name : String
    getter role : String
    getter expires_at : Int64

    def initialize(@subject, @organization_id, @deployment_id, @name, @role, @expires_at); end
  end

  module BillingStore
    abstract def customer(org : UUID) : String?
    abstract def attach_customer(org : UUID, customer : String) : String
    abstract def subscription_id(org : UUID) : String?
    abstract def eligible?(org : UUID) : Bool
    abstract def status(org : UUID) : String
    abstract def event_seen?(id : String) : Bool
    abstract def reconcile(org : UUID, &block : String -> Subscription) : Nil
    abstract def process_event(id : String, customer : String?, subscription : String?, &block : String -> Subscription) : Nil

    def admin(actor : Actor) : Nil
      raise Failure.new(403, "admin_required") unless actor.role == "admin" && !actor.restricted
    end
  end

  module DeploymentStore
    abstract def register(actor : Actor, origin : String) : {Deployment, String}
    abstract def deployments(org : UUID) : Array(Deployment)
    abstract def disable(actor : Actor, id : UUID) : Nil
    abstract def deployment(actor : Actor, id : UUID) : Deployment
  end

  module AuthorizationStore
    abstract def client(id : UUID, secret : String) : Deployment
    abstract def authorize(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String) : String

    def authorize_oidc(actor : Actor, id : UUID, browser : String, challenge : String, state : String, redirect : String, scope : String, nonce : String) : String
      authorize(actor, id, browser, challenge, state, redirect)
    end

    def exchange_response(target : Deployment, code : String, verifier : String, redirect : String, client_secret : String) : String
      {access_token: exchange(target, code, verifier, redirect, client_secret), token_type: "Bearer", expires_in: 3600, scope: "selfhost:operate"}.to_json
    end

    abstract def exchange(target : Deployment, code : String, verifier : String, redirect : String) : String

    def exchange(target : Deployment, code : String, verifier : String, redirect : String, client_secret : String) : String
      exchange(target, code, verifier, redirect)
    end

    abstract def identity(target : Deployment, token : String) : Identity?
    abstract def revoke(target : Deployment, token : String) : Nil
  end

  abstract class LicenseStore
    include BillingStore
    include DeploymentStore
    include AuthorizationStore
  end

  abstract class BillingGateway
    abstract def customer(organization_id : UUID) : String
    abstract def checkout(customer_id : String, organization_id : UUID, key : String) : String
    abstract def portal(customer_id : String) : String
    abstract def subscription(id : String) : Subscription
    abstract def customer_for_charge(id : String) : String
  end

  abstract class RemoteIdentity
    abstract def exchange(code : String, verifier : String) : String
    abstract def identity(token : String) : Identity?
    abstract def revoke(token : String) : Nil
  end

  # Exact origins: callbacks cannot smuggle credentials, a path, query or fragment.
  def self.origin(value : String) : String
    raise Failure.new(422, "https_origin_required") if value.bytesize > 500
    uri = URI.parse(value)
    uri.scheme = uri.scheme.try(&.downcase)
    uri.host = uri.host.try(&.downcase)
    uri.port = nil if uri.port == 443
    raise Failure.new(422, "https_origin_required") unless uri.host.try { |host| /\A[A-Za-z0-9.-]+\z/.matches?(host) }
    raise Failure.new(422, "https_origin_required") unless uri.scheme == "https" && uri.host && !uri.host.not_nil!.empty? && uri.user.nil? && uri.password.nil? && {"", "/"}.includes?(uri.path) && uri.query.nil? && uri.fragment.nil?
    raise Failure.new(422, "https_origin_required") unless uri.port.nil? || (1..65535).includes?(uri.port.not_nil!)
    uri.path = ""
    uri.to_s.rstrip('/')
  rescue URI::Error | ArgumentError
    raise Failure.new(422, "https_origin_required")
  end
end
