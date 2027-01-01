module JoobQUI::Api
  # The API's authentication rules written as an Azu configuration: who is refused with which code, the role order, the
  # second-factor enrolment gate and the CSRF header. The API owns a private `Azu::Configuration` (not the global one) so
  # its router, hooks and error codes do not touch anything else in the process.
  module AzuAuth
    def self.configure(config : Azu::Configuration) : Azu::Configuration
      # The API's defaults in one call: the error envelope, a 405 with `Allow`, no method override, and the body hygiene
      # (JSON content type, a JSON object). Errors are written by the configuration in force while the call runs, which is
      # this one.
      config.api_defaults!
      # A job's arguments and a worker's results are the customer's documents, and JSON text may hold a NUL (`\u0000`). Azu
      # would refuse the whole body: for an acknowledgement of 100 tasks, all of them, which then run again. Redis keeps
      # such text as it is; the names and texts that reach PostgreSQL are checked for control characters by their contracts.
      config.hygiene.allow_json_nul = true
      # Each error names its JQ code and documentation address beside `code` (`ErrorCodes`, errors/codes.json).
      config.error_envelope.jq_codes = true
      # Never the development error page: an unexpected error answers with a generic message, whatever the process runs as.
      config.env = Azu::Environment::Production
      auth = config.auth
      auth.enabled = true
      auth.role_hierarchy(Role.values.sort_by(&.value).map(&.wire))
      auth.unauthorized_code = "unauthenticated"
      auth.unauthorized_message = "Sign in required."
      auth.forbidden_code = "forbidden_role"
      auth.enrolment_error_code = "mfa_enrolment_required"
      auth.enrolment_error_message = "Set up two-factor authentication first: this account must have it before it can do anything else."

      csrf = config.csrf_guard
      csrf.enabled = true
      csrf.header_name = Handler::CSRF_HEADER
      csrf.expected_value = Handler::CSRF_VALUE
      csrf.error_code = "csrf"
      csrf.error_message = "Send the #{Handler::CSRF_HEADER}: #{Handler::CSRF_VALUE} header on state-changing requests."
      config
    end
  end
end
