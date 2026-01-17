module JoobQUI
  module Handlers
    # HTTP Security Headers Handler
    # Adds essential security headers to all HTTP responses
    class SecurityHeaders
      include HTTP::Handler

      def call(context : HTTP::Server::Context)
        # Set default Content-Type for HTML pages (API endpoints will override)
        path = context.request.path
        unless path.starts_with?("/api/") || path.starts_with?("/joobq/")
          context.response.content_type = "text/html; charset=utf-8"
        end

        # Prevent clickjacking attacks
        context.response.headers["X-Frame-Options"] = "SAMEORIGIN"

        # Prevent MIME type sniffing
        context.response.headers["X-Content-Type-Options"] = "nosniff"

        # Enable XSS filter in browsers
        context.response.headers["X-XSS-Protection"] = "1; mode=block"

        # Content Security Policy - restrict resource loading
        context.response.headers["Content-Security-Policy"] = [
          "default-src 'self'",
          "script-src 'self' 'unsafe-inline' 'unsafe-eval'",
          "style-src 'self' 'unsafe-inline'",
          "img-src 'self' data: https://www.gravatar.com",
          "font-src 'self'",
          "connect-src 'self' ws: wss:",
          "frame-ancestors 'self'",
        ].join("; ")

        # Strict Transport Security (only in production)
        if ENV["CRYSTAL_ENV"]? == "production"
          context.response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
        end

        # Referrer Policy - limit information leakage
        context.response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"

        # Permissions Policy - restrict browser features
        context.response.headers["Permissions-Policy"] = "geolocation=(), microphone=(), camera=()"

        call_next(context)
      end
    end
  end
end
