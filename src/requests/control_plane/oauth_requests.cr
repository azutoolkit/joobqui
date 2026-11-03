require "azu"
require "../../services/control_plane/job_ports"

module JoobQUI::ControlPlane
  module RequestBoundedBody
    def self.read(context : HTTP::Server::Context, expected_content_type : String, max_bytes : Int32) : String
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first == expected_content_type
      io = IO::Memory.new
      context.request.body.try { |body| IO.copy(body, io, max_bytes + 1) }
      raise ApiFailure.new(413, "request_too_large") if io.size > max_bytes
      io.to_s
    end
  end

  struct OAuthAuthorizeRequest
    include Azu::Request

    getter response_type : String
    getter client_id : String
    getter redirect_uri : String
    getter scope : String
    getter code_challenge : String
    getter code_challenge_method : String
    getter state : String
    getter nonce : String

    def initialize(
      @response_type : String = "",
      @client_id : String = "",
      @redirect_uri : String = "",
      @scope : String = "",
      @code_challenge : String = "",
      @code_challenge_method : String = "",
      @state : String = "",
      @nonce : String = "",
    )
    end

    def self.from_query(params : URI::Params) : self
      new(
        response_type: params["response_type"]?.to_s,
        client_id: params["client_id"]?.to_s,
        redirect_uri: params["redirect_uri"]?.to_s,
        scope: params["scope"]?.to_s,
        code_challenge: params["code_challenge"]?.to_s,
        code_challenge_method: params["code_challenge_method"]?.to_s,
        state: params["state"]?.to_s,
        nonce: params["nonce"]?.to_s,
      )
    end
  end

  struct OAuthTokenRequest
    include Azu::Request

    getter grant_type : String
    getter scope : String
    getter code : String
    getter code_verifier : String
    getter redirect_uri : String
    getter raw_body : String

    def initialize(
      @grant_type : String = "",
      @scope : String = "",
      @code : String = "",
      @code_verifier : String = "",
      @redirect_uri : String = "",
      @raw_body : String = "",
    )
    end

    def self.from_context(context : HTTP::Server::Context) : self
      text = RequestBoundedBody.read(context, "application/x-www-form-urlencoded", 8192)
      params = URI::Params.parse(text)
      context.request.body = text
      new(
        grant_type: params["grant_type"]?.to_s,
        scope: params["scope"]?.to_s,
        code: params["code"]?.to_s,
        code_verifier: params["code_verifier"]?.to_s,
        redirect_uri: params["redirect_uri"]?.to_s,
        raw_body: text,
      )
    end
  end

  struct OAuthTokenIntrospectRequest
    include Azu::Request

    getter token : String
    getter nonce : String
    getter raw_body : String

    def initialize(@token : String = "", @nonce : String = "", @raw_body : String = "")
    end

    def self.from_context(context : HTTP::Server::Context) : self
      text = RequestBoundedBody.read(context, "application/x-www-form-urlencoded", 8192)
      params = URI::Params.parse(text)
      context.request.body = text
      new(
        token: params["token"]?.to_s,
        nonce: params["nonce"]?.to_s,
        raw_body: text,
      )
    end
  end
end
