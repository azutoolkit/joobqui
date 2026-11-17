require "sync/mutex"

# The SDK version an SDK gateway caller names in `X-JoobQ-SDK: <lang>/<version>`, and whether it is behind the server.
# Standalone (stdlib and `sync` only), so its spec runs without the rest of the application.
module JoobQUI::Api::SdkVersion
  HEADER     = "X-JoobQ-SDK"
  MAX_HEADER = 64
  FORMAT     = /\A([a-z]{2,16})\/([0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9})\z/

  # `{language, version}`, or nil for an absent or garbled header.
  def self.parse(header : String?) : {String, String}?
    return nil if header.nil? || header.bytesize > MAX_HEADER
    FORMAT.match(header).try { |m| {m[1], m[2]} }
  end

  # Whether the SDK's MAJOR.MINOR is below the server's (the patch does not count). Both are `X.Y.Z`.
  def self.older_minor?(sdk : String, server : String) : Bool
    (minor_of(sdk) <=> minor_of(server)) < 0
  end

  private def self.minor_of(version : String) : {Int32, Int32}
    major, minor = version.split('.')
    {major.to_i, minor.to_i}
  end

  # Remembers which (language, version) pairs were already warned about, so each is logged once per process. Bounded:
  # once `CAP` pairs are known it adds nothing and answers false, so a caller inventing versions cannot grow it.
  class Warner
    CAP = 256

    def initialize
      @seen = Set({String, String}).new
      @lock = Sync::Mutex.new
    end

    def first_time?(language : String, version : String) : Bool
      @lock.synchronize do
        next false if @seen.size >= CAP
        !!@seen.add?({language, version})
      end
    end

    def size : Int32
      @lock.synchronize { @seen.size }
    end
  end
end
