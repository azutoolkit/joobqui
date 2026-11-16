module JoobQUI
  # What a production deployment must have set, checked once at startup (`src/app.cr`). Returns `{refusals, warnings}`:
  # the server does not start with a refusal, and says every warning loudly. Outside production nothing is refused.
  def self.boot_problems(env : Hash(String, String) = ENV.to_h, verification : Bool = AccountRecovery.verification_required?(env["JOOBQUI_REQUIRE_EMAIL_VERIFICATION"]?)) : {Array(String), Array(String)}
    refusals = [] of String
    warnings = [] of String
    return {refusals, warnings} unless env["CRYSTAL_ENV"]?.try(&.strip.downcase) == "production"

    if env["JOOBQUI_CLIENT_IP_HEADER"]?.try(&.strip.presence).nil?
      warnings << "JOOBQUI_CLIENT_IP_HEADER is not set. Behind a reverse proxy every visitor then counts as one client for rate limiting (sign-in, sign-up, password reset, worker join tokens): one attacker can lock everyone out, or the limits protect nothing. A proxy's X-Forwarded-Proto is not trusted either, so workers cannot join by token through a TLS proxy. Set it to the header your proxy sets (Fly-Client-IP, X-Real-IP...), or ignore this if clients connect directly."
    end

    ClientIp.count_warning(env["JOOBQUI_TRUSTED_PROXIES"]?).try { |message| warnings << message }

    mail_ready = EmailService.ready?(env["SMTP_HOST"]?, env["SMTP_USERNAME"]?) && !env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence).nil?
    if verification && !mail_ready
      refusals << "JOOBQUI_REQUIRE_EMAIL_VERIFICATION is on, but SMTP_HOST, SMTP_USERNAME and JOOBQUI_PUBLIC_URL are not all set, so no confirmation email can be sent and nobody could ever sign up. Configure them, or turn verification off."
    elsif !mail_ready
      warnings << "SMTP_HOST, SMTP_USERNAME or JOOBQUI_PUBLIC_URL is not set: password reset emails cannot be sent (requests are accepted and logged as not sent)."
    end

    {% if flag?(:dev_bypass) %}
      if %w[1 true yes on].includes?(env["JOOBQUI_LICENSE_DEV_BYPASS"]?.try(&.strip.downcase))
        refusals << "JOOBQUI_LICENSE_DEV_BYPASS is on: it skips the license check (and, with the shared SaaS login, signs every caller in as an admin). It is for local development only; this binary was built with -Ddev_bypass, so unset it in production."
      end
    {% end %}

    # The binary verifies licence tokens against pinned public keys. Distinguish three cases:
    #  - a trust root is configured and valid           -> nothing to say
    #  - no trust root at all (no baked key, no override) -> warn: the deployment is unlicensed but administerable
    #  - a trust root is configured but broken            -> refuse: it can never verify a licence and the message is misleading otherwise
    keys_state = begin
      JoobQUI::Licensing::TrustedKeys.resolve(env).nil? ? :unconfigured : :ok
    rescue JoobQUI::Licensing::Failure
      :invalid
    end
    if JoobQUI::Licensing::TrustedKeys.ignored_override?(env) || JoobQUI::Licensing::ProTrustedKeys.ignored_override?(env)
      warnings << "JOOBQUI_LICENSE_PUBLIC_KEYS / _FILE and JOOBQ_PRO_PUBLIC_KEYS are ignored by this build: licences are verified only against the keys compiled into the binary. Unset them."
    end
    case keys_state
    when :unconfigured
      warnings << "This binary has no licence verification key compiled in, so licence tokens cannot be verified: this deployment is unlicensed and the licensed routes will refuse. Core, health checks and local sign-in are unaffected."
    when :invalid
      refusals << "JOOBQUI_LICENSE_PUBLIC_KEYS / _FILE is set but unusable (malformed JSON, an unreadable file, both set at once, or a key that is not a 2048-bit-or-larger RSA public key). Fix the value or unset it."
    end

    if sdk_token = env["JOOBQUI_SDK_TOKEN"]?.try(&.strip.presence)
      Settings::Checks.sdk_token_problem(sdk_token).try { |problem| refusals << problem.sub("too weak:", "too weak for production:") }
    else
      warnings << "JOOBQUI_SDK_TOKEN is not set: the SDK gateway (/api/v1/sdk/*) answers 503 and no SDK worker can run jobs or workflows. Set it if you use the SDKs."
    end

    {refusals, warnings}
  end

  def self.boot_checks! : Nil
    refusals, warnings = boot_problems
    warnings.each { |text| STDERR.puts "WARNING: #{text}" }
    return if refusals.empty?

    refusals.each { |text| STDERR.puts "ERROR: #{text}" }
    exit 1
  end
end
