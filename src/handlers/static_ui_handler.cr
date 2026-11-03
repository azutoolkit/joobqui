require "http"
require "mime"

module JoobQUI::Api
  # Serves the built console (Nuxt `generate` output) under `/ui/`, with an SPA fallback for client-side
  # routes. Fingerprinted assets are cached for a year; HTML never is, so a deploy takes effect at once.
  class StaticUi
    include HTTP::Handler

    PREFIX = "/ui"

    def initialize(@root : String)
      @root = File.expand_path(@root)
      @root = File.realpath(@root) if Dir.exists?(@root) # a mounted volume is often a symlink
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == PREFIX || path.starts_with?("#{PREFIX}/")
      return method_not_allowed(context) unless {"GET", "HEAD"}.includes?(context.request.method)

      relative = URI.decode(path[PREFIX.size..]).lstrip('/')
      return context.response.respond_with_status(400) if relative.includes?('\0')

      file = resolve(relative)
      if file
        send_file(context, file, immutable: file.starts_with?("#{root_path}/_nuxt/")) # the real path, not the one asked for
      elsif spa_route?(relative)
        fallback(context)
      else
        context.response.respond_with_status(404)
      end
    end

    private def root_path : String
      @root = File.realpath(@root) if Dir.exists?(@root)
      @root
    rescue
      @root
    end

    # File types the build emits. A missing file of one of these answers 404 (not the app shell, which would be served as a
    # script or a stylesheet and hide the mistake). Any other path with a dot, such as a run id like `run.v2` in
    # `/ui/workflow-archive/run.v2`, is a client-side route and gets the shell.
    ASSET_EXTENSIONS = %w[.js .mjs .css .map .json .png .jpg .jpeg .gif .webp .avif .svg .ico .woff .woff2 .ttf .otf .eot
      .txt .xml .webmanifest .html .wasm .mp4 .webm .pdf .csv .zip .gz]

    private def spa_route?(relative : String) : Bool
      return true if relative.empty?
      return false if relative.starts_with?("_nuxt/") # build output: a missing file there is a 404 whatever its extension

      extension = File.extname(relative).downcase
      extension.empty? || !ASSET_EXTENSIONS.includes?(extension)
    end

    # A real file inside the root, or nil. `..` and symlink escapes are rejected.
    private def resolve(relative : String) : String?
      return if relative.includes?('\0')

      base = root_path
      candidates = relative.empty? ? ["index.html"] : [relative, File.join(relative, "index.html"), "#{relative}.html"]
      candidates.each do |candidate|
        full = File.expand_path(candidate, base)
        next unless full.starts_with?(base + "/") && File.file?(full)

        real = File.realpath(full)
        return real if real.starts_with?(base + "/") || real == base
      end
      nil
    end

    private def fallback(context : HTTP::Server::Context) : Nil
      page = resolve("200.html") || resolve("index.html")
      page ? send_file(context, page, immutable: false) : context.response.respond_with_status(404)
    end

    private def send_file(context : HTTP::Server::Context, file : String, immutable : Bool) : Nil
      context.response.content_type = MIME.from_filename(file, "application/octet-stream")
      context.response.headers["Cache-Control"] = immutable ? "public, max-age=31536000, immutable" : "no-cache"
      context.response.headers["X-Content-Type-Options"] = "nosniff"
      return if context.request.method == "HEAD"

      File.open(file) { |io| IO.copy(io, context.response) }
    end

    private def method_not_allowed(context : HTTP::Server::Context) : Nil
      context.response.headers["Allow"] = "GET, HEAD"
      context.response.respond_with_status(405)
    end
  end
end
