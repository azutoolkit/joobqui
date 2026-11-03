require "http/cookie"

module JoobQUI
  module SessionCookies
    CONTROL_SESSION_COOKIE = "joobqui.control_session"
    MFA_CHALLENGE_COOKIE   = "joobqui.mfa_challenge"
    OIDC_COOKIE            = "joobqui.oidc"
    SAAS_ACCESS_COOKIE     = "joobqui.saas"
    SAAS_STATE_COOKIE      = "joobqui.saas_state"

    def self.control_session(token : String, max_age : Time::Span = 1.hour) : HTTP::Cookie
      HTTP::Cookie.new(
        CONTROL_SESSION_COOKIE,
        token,
        path: "/",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Strict,
        max_age: max_age,
      )
    end

    def self.clear_control_session : HTTP::Cookie
      HTTP::Cookie.new(
        CONTROL_SESSION_COOKIE,
        "",
        path: "/",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Strict,
        max_age: 0.seconds,
      )
    end

    def self.mfa_challenge(challenge : String, max_age : Time::Span = 5.minutes) : HTTP::Cookie
      HTTP::Cookie.new(
        MFA_CHALLENGE_COOKIE,
        challenge,
        path: "/auth/login/mfa",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Strict,
        max_age: max_age,
      )
    end

    def self.oidc_binding(binding : String, path : String = "/auth/oidc", max_age : Time::Span = 5.minutes) : HTTP::Cookie
      HTTP::Cookie.new(
        OIDC_COOKIE,
        binding,
        path: path,
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Lax,
        max_age: max_age,
      )
    end

    def self.clear_oidc_binding(path : String = "/auth/oidc") : HTTP::Cookie
      HTTP::Cookie.new(
        OIDC_COOKIE,
        "",
        path: path,
        secure: true,
        http_only: true,
        max_age: 0.seconds,
      )
    end

    def self.saas_access(token : String, max_age : Time::Span = 1.hour) : HTTP::Cookie
      HTTP::Cookie.new(
        SAAS_ACCESS_COOKIE,
        token,
        path: "/",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Strict,
        max_age: max_age,
      )
    end

    def self.clear_saas_access : HTTP::Cookie
      HTTP::Cookie.new(
        SAAS_ACCESS_COOKIE,
        "",
        path: "/",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Lax,
        max_age: 0.seconds,
      )
    end

    def self.saas_state(state : String, max_age : Time::Span = 5.minutes) : HTTP::Cookie
      HTTP::Cookie.new(
        SAAS_STATE_COOKIE,
        state,
        path: "/api/v1/saas",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Lax,
        max_age: max_age,
      )
    end

    def self.clear_saas_state : HTTP::Cookie
      HTTP::Cookie.new(
        SAAS_STATE_COOKIE,
        "",
        path: "/api/v1/saas",
        secure: true,
        http_only: true,
        samesite: HTTP::Cookie::SameSite::Lax,
        max_age: 0.seconds,
      )
    end
  end
end
