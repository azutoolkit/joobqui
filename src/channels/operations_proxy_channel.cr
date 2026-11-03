require "azu"
require "http/web_socket"
require "../services/control_plane/auth"

module JoobQUI::ControlPlane
  class OperationsProxyChannel < Azu::Channel
    @upstream : HTTP::WebSocket?
    @auth : Authenticator?
    @principal : Principal?
    @env : UUID?
    @token : String = ""
    @release : Proc(Nil)?
    @accessible : Proc(Principal, UUID, Bool)?

    def self.ping_interval : Time::Span?
      nil
    end

    def self.idle_timeout : Time::Span?
      nil
    end

    def initialize(socket : HTTP::WebSocket)
      super(socket)
    end

    def configure(
      @upstream : HTTP::WebSocket,
      @auth : Authenticator,
      @principal : Principal,
      @env : UUID,
      @token : String,
      @release : Proc(Nil),
      @accessible : Proc(Principal, UUID, Bool),
    ) : self
      self
    end

    def on_connect
      upstream = @upstream.not_nil!
      auth = @auth.not_nil!
      principal = @principal.not_nil!
      env = @env.not_nil!
      release = @release.not_nil!
      accessible = @accessible.not_nil!

      upstream.on_message { |message| send(message) }
      upstream.on_binary { |binary| send(binary) }
      upstream.on_close do
        release.call
        close rescue nil
      end

      spawn do
        loop do
          sleep 5.seconds
          break if socket.closed? || upstream.closed?
          current = auth.authenticate(@token, principal.organization_id.to_s)
          unless current && !current.mfa_enrolling && current.account_id == principal.account_id && current.role == principal.role && accessible.call(current, env)
            close(HTTP::WebSocket::CloseCode::PolicyViolation)
            upstream.close
            break
          end
        end
      rescue
        close rescue nil
        upstream.close rescue nil
      end

      spawn do
        upstream.run
      rescue
        close rescue nil
      ensure
        release.call
      end
    end

    def on_message(message : String)
      @upstream.try(&.send(message))
    end

    def on_binary(binary : Bytes)
      @upstream.try(&.send(binary))
    end

    def on_ping(message : String)
    end

    def on_pong(message : String)
    end

    def on_close(code : HTTP::WebSocket::CloseCode?, message : String?)
      @release.try(&.call)
      @upstream.try(&.close) rescue nil
    end
  end
end
