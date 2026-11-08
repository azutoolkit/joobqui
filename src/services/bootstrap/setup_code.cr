require "crypto/subtle"
require "openssl/hmac"
require "random/secure"
require "sync/mutex"

module JoobQUI::Bootstrap
  # The one-time code that proves the person running the wizard can read the server's logs, and the short-lived cookie
  # a right code earns. Both live only in this process: a restart prints a new code.
  class SetupCode
    ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" # no 0/O or 1/I
    # Wrong tries allowed a minute (right codes are not counted). The code holds about 60 bits, so this stops guessing;
    # a stranger who keeps sending wrong codes still blocks everyone while they do, as any limit would.
    MAX_ATTEMPTS = 20
    WINDOW       = 1.minute
    SESSION_TTL  = 30.minutes
    COOKIE       = "joobqui_setup"

    getter code : String
    @cookie_key : Bytes
    @attempts : Array(Time::Instant)
    @lock : Sync::Mutex

    def initialize(@code : String = SetupCode.generate, @clock : -> Time = -> { Time.utc },
                   @instant : -> Time::Instant = -> { Time.instant })
      @cookie_key = Random::Secure.random_bytes(32)
      @attempts = [] of Time::Instant
      @lock = Sync::Mutex.new
    end

    def self.generate : String
      String.build do |io|
        12.times do |i|
          io << '-' if i > 0 && i % 4 == 0
          io << ALPHABET[Random::Secure.rand(ALPHABET.size)]
        end
      end
    end

    # :ok, :wrong or :throttled (too many wrong tries in the last minute).
    def check(given : String) : Symbol
      @lock.synchronize do
        now = @instant.call
        @attempts.reject! { |at| now - at > WINDOW }
        return :throttled if @attempts.size >= MAX_ATTEMPTS
        return :ok if Crypto::Subtle.constant_time_compare(normalize(given), normalize(@code))
        @attempts << now
        :wrong
      end
    end

    # A cookie value valid for SESSION_TTL: `<expiry>.<hmac>`.
    def session_token : String
      expiry = (@clock.call + SESSION_TTL).to_unix
      "#{expiry}.#{sign(expiry)}"
    end

    def valid_session?(token : String?) : Bool
      expiry, _, mac = (token || return false).partition('.')
      at = expiry.to_i64? || return false
      return false if at < @clock.call.to_unix
      Crypto::Subtle.constant_time_compare(mac, sign(at))
    end

    private def sign(expiry : Int64) : String
      OpenSSL::HMAC.hexdigest(:sha256, @cookie_key, "setup:#{expiry}")
    end

    private def normalize(text : String) : String
      text.upcase.gsub(/[^A-Z0-9]/, "")
    end
  end
end
