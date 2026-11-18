require "sync/mutex"

# The SDK version an SDK gateway caller names in `X-JoobQ-SDK: <lang>/<version>`, and whether it is behind the server.
# Standalone (stdlib and `sync` only), so its spec runs without the rest of the application.
module JoobQUI::Api::SdkVersion
  HEADER     = "X-JoobQ-SDK"
  MAX_HEADER = 64
  FORMAT     = /\A([a-z]{2,16})\/([0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9})\z/
  NUMBERED   = /\A([0-9]{1,9})\.([0-9]{1,9})(\.[0-9]{1,9})?\z/
  TRIPLE     = /\A([0-9]{1,9})\.([0-9]{1,9})\.([0-9]{1,9})\z/

  # `{language, version}`, or nil for an absent or garbled header.
  def self.parse(header : String?) : {String, String}?
    return nil if header.nil? || header.bytesize > MAX_HEADER # a cost guard: FORMAT alone refuses anything longer
    return nil unless header.ascii_only?                      # invalid UTF-8 would make the match raise
    FORMAT.match(header).try { |m| {m[1], m[2]} }
  end

  # Whether the SDK's MAJOR.MINOR is below the server's (the patch does not count). False when either is not `X.Y[.Z]`.
  def self.older_minor?(sdk : String, server : String) : Bool
    mine, theirs = minor_of(sdk), minor_of(server)
    !!(mine && theirs && (mine <=> theirs) < 0)
  end

  # Whether the SDK's whole X.Y.Z is below *minimum*. False without a minimum, or when either is not exactly `X.Y.Z`.
  def self.below?(sdk : String, minimum : String?) : Bool
    mine, floor = triple_of(sdk), minimum.try { |m| triple_of(m) }
    !!(mine && floor && (mine <=> floor) < 0)
  end

  # Whether *text* is exactly `X.Y.Z`.
  def self.version?(text : String) : Bool
    !triple_of(text).nil?
  end

  private def self.triple_of(version : String) : {Int32, Int32, Int32}?
    return nil unless version.ascii_only? # invalid UTF-8 (a setting from the environment) would make the match raise
    TRIPLE.match(version).try { |m| {m[1].to_i, m[2].to_i, m[3].to_i} }
  end

  private def self.minor_of(version : String) : {Int32, Int32}?
    NUMBERED.match(version).try { |m| {m[1].to_i, m[2].to_i} }
  end

  # Remembers which (language, version) pairs were already warned about, so each is logged once per process. Bounded:
  # once `CAP` pairs are known it adds nothing and answers false, so a caller inventing versions cannot grow it.
  class Warner
    CAP = 256

    def initialize
      @seen = Set({String, String}).new
      @lock = Sync::Mutex.new
      @announced = false
    end

    def first_time?(language : String, version : String) : Bool
      @lock.synchronize do
        next false if @seen.size >= CAP
        !!@seen.add?({language, version})
      end
    end

    # True exactly once, the first time it is asked after the cap is reached, so the caller can say warnings stopped.
    def saturated_announcement? : Bool
      @lock.synchronize do
        next false if @announced || @seen.size < CAP
        @announced = true
      end
    end

    def size : Int32
      @lock.synchronize { @seen.size }
    end
  end
end
