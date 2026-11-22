require "digest/sha256"
require "base64"
require "sync/mutex"

module JoobQUI
  # The `script-src` of a console policy without `'unsafe-inline'` or `'unsafe-eval'`: `'self'` plus the SHA-256 of
  # each inline script the built console carries (its import map, the colour-mode script and Nuxt's configuration,
  # which changes with every build). The hashes are read once from the HTML files of the directory the console is
  # served from, so a policy always matches the build beside it. A directory without HTML gives `'self'` alone.
  module ScriptPolicy
    INLINE = /<script\b([^>]*)>(.*?)<\/script>/mi
    # A JSON data block is never executed, so it needs no permission.
    DATA   = /\btype\s*=\s*["']?application\/(?:ld\+)?json/i
    SOURCE = /\bsrc\s*=/i
    # More inline scripts than this means the directory is not a console build: do not send a header of any size.
    LIMIT = 32

    @@cache = {} of String => String
    @@lock = Sync::Mutex.new

    def self.sources(directory : String) : String
      @@lock.synchronize { @@cache[directory] ||= (["'self'"] + hashes(directory)).join(" ") }
    end

    # `policy` with its `script-src` replaced by this directory's.
    def self.apply(policy : Array(String), directory : String) : String
      policy.map { |entry| entry.starts_with?("script-src") ? "script-src #{sources(directory)}" : entry }.join("; ")
    end

    def self.hashes(directory : String) : Array(String)
      found = Set(String).new
      return [] of String unless Dir.exists?(directory)
      Dir.glob(File.join(Path[directory].to_posix.to_s, "**", "*.html")).sort!.each do |file|
        File.read(file).scan(INLINE) do |match|
          attributes, body = match[1], match[2]
          next if body.blank? || attributes.matches?(SOURCE) || attributes.matches?(DATA)
          found << "'sha256-#{Base64.strict_encode(Digest::SHA256.digest(body))}'"
        end
      end
      found.size > LIMIT ? [] of String : found.to_a.sort!
    rescue File::Error
      [] of String
    end

    def self.reset : Nil
      @@lock.synchronize { @@cache.clear }
    end
  end
end
