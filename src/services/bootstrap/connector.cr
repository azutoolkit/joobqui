require "base64"
require "log"
require "random/secure"
require "sync/mutex"

module JoobQUI::Bootstrap
  # How a self-hosted server connects to its admin's JoobQ organization. Two ways, both ending with the licence key:
  #
  # - device code: `authorize` asks the portal for a short user code (shown to the admin, who approves it on the portal)
  #   and a device code that only this process knows; `poll` asks with the device code until the admin decided;
  # - enrollment token: `enroll` presents a token an org admin made on the portal (unattended installs).
  #
  # The server sends its installation public key (`public_key`) either way. The real one is `JoobQConnect`; specs use a
  # fake. Standard library only: the setup wizard runs before anything else is loaded.
  abstract class Connector
    record Authorization, device_code : String, user_code : String, verification_uri : String,
      verification_uri_complete : String, expires_in : Int32, interval : Int32 do
      def inspect(io : IO) : Nil
        io << "Connector::Authorization(" << user_code << ", [redacted])"
      end
    end

    record Connected, license_key : String, organization_id : String, tier : String, origin : String, organization_name : String = "" do
      def inspect(io : IO) : Nil
        io << "Connector::Connected(" << organization_id << ", " << tier << ", " << origin << ", [redacted])"
      end
    end

    # A refusal with a code the wizard shows (never a secret). `slow_down` is one too: the caller waits longer.
    class Refused < Exception
      getter code : String
      # The portal's HTTP status, when it answered.
      getter http_status : Int32?

      def initialize(@code : String, message : String, @http_status : Int32? = nil)
        super(message)
      end

      # Whether to suggest removing the licence here anyway (`--force`, the console's "Disconnect with force"): the
      # portal no longer accepts the credentials (401) or knows the deployment (404). Not for a clock the portal finds
      # off: that is fixed on this host.
      def forceable? : Bool
        http_status.in?(401, 404) && code != "signature_clock_skew"
      end
    end

    # The base64 public key of the installation key with this private *seed*.
    abstract def public_key(seed : Bytes) : String
    abstract def authorize(origin : String, name : String, public_key : String) : Authorization
    # The licence once the admin approved (verified, issued for *origin*); nil while they have not decided yet.
    abstract def poll(device_code : String, origin : String) : Connected?
    abstract def enroll(token : String, origin : String, name : String, public_key : String) : Connected

    # What a licence saved earlier says (organization, tier, address), for the wizard to show; nil when unreadable.
    abstract def describe(license_key : String) : Connected?

    # Tells the portal this server disconnects itself (its deployment is disabled), authenticated by the deployment's
    # own credentials and, with *seed*, its installation key's signature. Raises `Refused`.
    abstract def disconnect(license_key : String, seed : Bytes?) : Nil
  end

  # One device-code connect, from the codes to the outcome: polls at the portal's interval (longer after `slow_down`,
  # backing off while the portal cannot be reached) until the admin approved, denied, or the code expired. Used by the
  # setup wizard (in a fiber) and by `joobqui-selfhosted connect` (in the foreground).
  class DeviceSession
    Log = ::Log.for("joobqui.setup")

    MAX_INTERVAL = 60.seconds

    getter authorization : Connector::Authorization
    getter origin : String
    getter seed : Bytes

    @status = "pending"
    @error : String? = nil
    @cancelled = false
    @lock = Sync::Mutex.new

    def initialize(@connector : Connector, @authorization : Connector::Authorization, @origin : String, @seed : Bytes,
                   @pause : Proc(Time::Span, Nil)? = nil,
                   @clock : Proc(Time::Instant) = -> { Time.instant })
      @started = @clock.call
    end

    # Woken by `cancel`, so a replaced session stops at once instead of after its poll interval.
    @wake = ::Channel(Nil).new(1)

    private def wait(span : Time::Span) : Nil
      if pause = @pause
        pause.call(span)
      else
        select
        when @wake.receive
        when timeout(span)
        end
      end
    end

    # `pending`, `connected`, `denied`, `expired`, `failed` or `cancelled`.
    def status : String
      @lock.synchronize { @status }
    end

    # The refusal code of a `failed` session.
    def error : String?
      @lock.synchronize { @error }
    end

    # Prints the code and the link where the server's operator reads its output (the setup code is printed there too).
    def self.announce(authorization : Connector::Authorization, io : IO = STDOUT) : Nil
      line = "=" * 64
      io.puts line
      io.puts "  To connect this server to JoobQ, open #{authorization.verification_uri}"
      io.puts "  (signed in as an admin of your organization) and enter this code:"
      io.puts
      io.puts "      #{authorization.user_code}"
      io.puts
      io.puts "  Or open #{authorization.verification_uri_complete}"
      io.puts "  The code works once and expires in #{(authorization.expires_in / 60).ceil.to_i} minutes."
      io.puts line
      io.flush
    end

    def cancel : Nil
      @lock.synchronize do
        @cancelled = true
        @status = "cancelled" if @status == "pending"
      end
      select
      when @wake.send(nil)
      else
      end
    end

    def expires_in : Int32
      left = @authorization.expires_in - (@clock.call - @started).total_seconds.to_i
      left.clamp(0, @authorization.expires_in)
    end

    # Polls until the session ends; yields the licence once, when the admin approved.
    def run(& : Connector::Connected ->) : Nil
      interval = @authorization.interval.clamp(1, 60).seconds
      while status == "pending"
        wait(interval)
        break unless status == "pending"
        if expires_in <= 0
          finish("expired")
          break
        end
        begin
          if connected = @connector.poll(@authorization.device_code, @origin)
            yield connected
            finish("connected")
          end
        rescue ex : Connector::Refused
          case ex.code
          when "slow_down"
            interval += 5.seconds
          when "license_service_unavailable"
            interval = {interval * 2, MAX_INTERVAL}.min
          when "access_denied"
            finish("denied")
          when "expired_token", "invalid_grant"
            finish("expired")
          else
            finish("failed", ex.code)
          end
        end
      end
    end

    private def finish(state : String, error : String? = nil) : Nil
      @lock.synchronize do
        return unless @status == "pending"
        @status = state
        @error = error
      end
    end
  end
end
