module JoobQUI
  # One-off tasks that run instead of the server, e.g. `bin/joobqui accounts:create ada@example.com ada`. They go
  # straight to the account system, so they work whatever `JOOBQUI_SIGNUP` says.
  module Cli
    USAGE = <<-TEXT
      Tasks (run instead of the server):
        accounts:create EMAIL USERNAME [--role ROLE]   create an account; the password is read from JOOBQUI_ACCOUNT_PASSWORD,
                                                       or asked for. ROLE is viewer, operator or admin: the default is admin
                                                       for the first account and operator after that
        accounts:role EMAIL ROLE                       change an account's role (its sessions end)
        accounts:erase EMAIL --yes                     erase an account for good: deactivate it, end its sessions, revoke its tokens and
                                                       replace its email and username with erased-<id>@invalid (the audit trail stays,
                                                       with the old email rewritten). Refused for the last active admin. --yes is required
        accounts:mfa:reset EMAIL                       remove an account's two-factor authentication (lost phone), end its sessions and revoke its tokens;
                                                       a role that must have it enrols again at the next sign-in
        invites:create [DAYS] [--role ROLE]            print a one-use sign-up invite code, valid for DAYS (1 to 365, default 7);
                                                       the account made with it gets ROLE (default viewer)
        license:status                                 inspect the active self-hosted license tier, seat usage and expiration
        license:refresh                                check in with the JoobQ licence portal now and keep the renewed licence
        keyspace:migrate [--queue NAME]... [--all-found] [--leave-unnamed] [--dry-run] [--ignore-leases]   move a Redis from before JoobQ 0.8 to its joobq:v1: keys; stop the server, the SDK workers
                                                       and every JoobQ worker first. --dry-run lists what would move and moves nothing. A list is moved as
                                                       a queue only if the configuration names it, --queue names it, or --all-found is given; with none of
                                                       those, lists nobody named stop the run (exit 1) unless --leave-unnamed. Refused while a JoobQ worker has a
                                                       heartbeat or SDK workers hold unexpired task leases (--ignore-leases when they are gone)
        sdk:openapi [OUTPUT_PATH]                      export the Polyglot SDK Gateway OpenAPI 3.1 spec (default openapi/joobq-sdk.openapi.json)
        sdk:generate [--lang LANG]                     render the 8 thin polyglot SDKs from Crinja templates (templates/sdks -> sdks/)
      TEXT

    # Anything shaped like `task:name` is meant as a task, so a typo is refused instead of starting the server.
    def self.task?(args : Array(String)) : Bool
      args.first?.try(&.includes?(':')) || false
    end

    # Runs the task named by the first argument and returns the process exit status.
    def self.run(args : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      # `--role` belongs to the tasks that make an account or an invite; another task refuses it as an unknown flag.
      args, role_name = take_option(args, "--role") if {"accounts:create", "invites:create"}.includes?(args.first?)
      role = Api::Role.from_wire?(role_name) if role_name
      if role_name && role.nil?
        stderr.puts "Unknown role #{role_name.inspect}: use viewer, operator or admin."
        return 1
      end

      case args.first?
      when "accounts:create"    then create_account(args, role, stdout, stderr)
      when "accounts:role"      then change_role(args, stdout, stderr)
      when "accounts:erase"     then erase_account(args, stdout, stderr)
      when "accounts:mfa:reset" then reset_mfa(args, stdout, stderr)
      when "invites:create"     then create_invite(args, role, stdout, stderr)
      when "license:status"     then license_status(stdout, stderr)
      when "license:refresh"    then license_refresh(stdout, stderr)
      when "keyspace:migrate"   then migrate_keyspace(args, stdout, stderr)
      when "sdk:openapi"        then export_sdk_openapi(args, stdout, stderr)
      when "sdk:generate"       then generate_sdks(args, stdout, stderr)
      else
        stderr.puts "Unknown task #{args.first?.inspect}.\n#{USAGE}"
        1
      end
    end

    # Takes `--name value` out of the arguments.
    private def self.take_option(args : Array(String), name : String) : {Array(String), String?}
      index = args.index(name)
      return {args, nil} unless index

      rest = args.dup
      rest.delete_at(index)
      {rest, index < rest.size ? rest.delete_at(index) : ""}
    end

    private def self.create_account(args : Array(String), role : Api::Role?, stdout : IO, stderr : IO) : Int32
      email, username = args[1]?, args[2]?
      unless email && username
        stderr.puts "accounts:create needs an email and a username.\n#{USAGE}"
        return 1
      end

      password = ENV["JOOBQUI_ACCOUNT_PASSWORD"]?.presence || ask_password(stderr)
      unless password
        stderr.puts "No password: set JOOBQUI_ACCOUNT_PASSWORD, or run this from a terminal."
        return 1
      end

      role ||= AccountRecord.count == 0 ? Api::Role::Admin : Api::Role::Operator
      AccountService.new.create(email, username, password, role)
      audit("account.create", email.strip.downcase, role.wire)
      stdout.puts "Created the #{role.wire} account #{email.strip.downcase}."
      0
    rescue ex : AccountService::Error
      audit("account.create", email.to_s.strip.downcase, outcome: "failure")
      stderr.puts "Not created: #{ex.message}"
      1
    end

    private def self.change_role(args : Array(String), stdout : IO, stderr : IO) : Int32
      email, name = args[1]?, args[2]?
      role = Api::Role.from_wire?(name)
      unless email && role
        stderr.puts "accounts:role needs an email and a role (viewer, operator or admin).\n#{USAGE}"
        return 1
      end

      account = AccountRecord.find_by(email: email.strip.downcase)
      unless account
        stderr.puts "No account for #{email.strip.downcase}."
        return 1
      end

      # The intent is recorded first, and the change does not happen if it cannot be.
      change = "#{account.role} -> #{role.wire}"
      unless audit("account.role", account.email, change, outcome: "pending")
        stderr.puts "Not changed: the audit log could not be written."
        return 1
      end

      changed = AccountDirectory.new.change_role(account.id.not_nil!, role)
      extras = changed.revoked_tokens > 0 ? "; #{changed.revoked_tokens} token#{"s" unless changed.revoked_tokens == 1} revoked" : ""
      if changed.sessions_ended
        audit("account.role", account.email, change + extras)
        stdout.puts "#{account.email} is now #{role.wire}; its sessions have ended."
        0
      else
        audit("account.role", account.email, "role changed, sessions not ended#{extras}", outcome: "failure")
        stderr.puts "The role was changed, but Redis could not end the account's sessions; run the same command again once Redis is back."
        1
      end
    rescue ex : Api::Directory::LastAdmin | Api::Directory::Invalid | Api::Directory::NotFound
      audit("account.role", email.to_s.strip.downcase, ex.message, outcome: "failure")
      stderr.puts "Not changed: #{ex.message}"
      1
    rescue ex
      # Anything else (the database, Redis): the intent row is already there, so say how it ended.
      audit("account.role", email.to_s.strip.downcase, "error: #{ex.class}: #{ex.message}", outcome: "failure")
      stderr.puts "Not changed, or not completely: #{ex.message}. Check the account's role before running it again."
      1
    end

    # Irreversible, so it asks for `--yes`; the intent is recorded first (by account id: the email is about to go), and
    # the account is not touched if that cannot be written.
    private def self.erase_account(args : Array(String), stdout : IO, stderr : IO) : Int32
      confirmed = args.includes?("--yes")
      args = args.reject("--yes")
      email = args[1]?
      unless email && args.size == 2
        stderr.puts "accounts:erase needs an email and --yes.\n#{USAGE}"
        return 1
      end

      account = AccountRecord.find_by(email: email.strip.downcase)
      unless account
        stderr.puts "No account for #{email.strip.downcase}."
        return 1
      end

      id = account.id.not_nil!
      target = "account #{id}"
      unless confirmed
        stderr.puts "This erases #{account.email} for good (id #{id}). Run it again with --yes to do it."
        return 1
      end
      unless audit("account.erase", target, outcome: "pending")
        stderr.puts "Not erased: the audit log could not be written."
        return 1
      end

      erased = AccountGovernance.new.erase(id)
      detail = "#{erased.revoked_tokens} token#{"s" unless erased.revoked_tokens == 1} revoked, #{erased.audit_rows} audit rows rewritten#{", sessions not ended" unless erased.sessions_ended}"
      audit("account.erase", target, detail)
      stdout.puts "Erased account #{id}; it is now #{erased.tombstone}. #{detail}."
      stderr.puts "Redis could not end the account's sessions; they expire by themselves, and the account is inactive." unless erased.sessions_ended
      0
    rescue ex : Api::Directory::LastAdmin | Api::Directory::NotFound | Api::Governance::AlreadyErased
      audit("account.erase", "account #{account.try(&.id)}", ex.message, outcome: "failure")
      stderr.puts "Not erased: #{ex.message}"
      1
    rescue ex
      audit("account.erase", "account #{account.try(&.id)}", "error: #{ex.class}", outcome: "failure")
      stderr.puts "Not erased, or not completely: #{ex.message}. Look at the account before running it again."
      1
    end

    private def self.reset_mfa(args : Array(String), stdout : IO, stderr : IO) : Int32
      email = args[1]?.try(&.strip.downcase)
      unless email && !email.empty?
        stderr.puts "accounts:mfa:reset needs an email.\n#{USAGE}"
        return 1
      end

      account = AccountRecord.find_by(email: email)
      unless account
        stderr.puts "No account for #{email}."
        return 1
      end

      # The intent is recorded first, and the reset does not happen if it cannot be.
      unless audit("mfa.reset", account.email, "from the command line", outcome: "pending")
        stderr.puts "Not reset: the audit log could not be written."
        return 1
      end

      id = account.id.not_nil!
      PgMfaStore.new.disable(id)
      if SecurityReset.run(id).complete
        audit("mfa.reset", account.email, "factor removed, sessions ended, tokens revoked")
        stdout.puts "Two-factor authentication is off for #{account.email}; its sessions have ended and its tokens are revoked."
        0
      else
        audit("mfa.reset", account.email, "factor removed, sessions or tokens NOT dealt with", outcome: "failure")
        stderr.puts "Two-factor authentication was removed, but the account's sessions or tokens could not be ended (Redis or the database did not answer); run the same command again."
        1
      end
    rescue ex
      audit("mfa.reset", email.to_s, "error: #{ex.class}", outcome: "failure")
      stderr.puts "Not reset, or not completely: #{ex.message}. Run the command again."
      1
    end

    private def self.create_invite(args : Array(String), role : Api::Role?, stdout : IO, stderr : IO) : Int32
      days = args[1]? ? args[1].to_i? : 7
      unless days && days.in?(1..365)
        stderr.puts "invites:create takes a number of days from 1 to 365.\n#{USAGE}"
        return 1
      end

      role ||= Api::Role::Viewer
      code = Api::Invites.new(JoobQ::RedisStore.instance.redis).create(days.days, role)
      audit("invite.create", role.wire, "valid #{days} days") # never the code itself
      stdout.puts code
      stderr.puts "That code works once, for #{days} day#{"s" unless days == 1}, and makes a #{role.wire} account. Sign-up needs JOOBQUI_SIGNUP=invite to ask for it."
      0
    end

    private record KeyspaceOptions, queues : Array(String), dry_run : Bool, all_found : Bool, ignore_leases : Bool, leave_unnamed : Bool do
      # Nobody said what to do with the lists that are not queues of the configuration.
      def undecided? : Bool
        queues.empty? && !all_found && !leave_unnamed
      end
    end

    private def self.keyspace_options(args : Array(String)) : KeyspaceOptions?
      queues = [] of String
      dry_run = all_found = ignore_leases = leave_unnamed = false
      rest = args[1..]
      index = 0
      while index < rest.size
        case arg = rest[index]
        when "--dry-run"       then dry_run = true
        when "--all-found"     then all_found = true
        when "--ignore-leases" then ignore_leases = true
        when "--leave-unnamed" then leave_unnamed = true
        when "--queue"
          value = rest[index += 1]? || return
          return if value.starts_with?("--")
          queues << value
        else
          return unless arg.starts_with?("--queue=")
          queues << arg.lchop("--queue=")
        end
        index += 1
      end
      return if queues.any? { |name| name.empty? || name.starts_with?("--") }

      KeyspaceOptions.new(queues, dry_run, all_found, ignore_leases, leave_unnamed)
    end

    # Key names come from Redis, so they may hold control characters: they are printed escaped.
    private def self.keyspace_listing(names : Array(String), limit : Int32 = 50, quote : Bool = true) : String
      shown = names.first(limit).map { |name| "  #{quote ? name.inspect : name}" }.join('\n')
      names.size > limit ? "#{shown}\n  ... and #{names.size - limit} more" : shown
    end

    private def self.migrate_keyspace(args : Array(String), stdout : IO, stderr : IO) : Int32
      options = keyspace_options(args)
      unless options
        stderr.puts "keyspace:migrate takes --queue NAME (repeatable, a plain name), --all-found, --leave-unnamed, --ignore-leases and --dry-run.\n#{USAGE}"
        return 1
      end
      if (owned = options.queues.find { |name| KeyspaceMigrate.owned?(name) })
        stderr.puts "#{owned.inspect} is a key of JoobQ, JoobQ Pro or this console, not a queue."
        return 1
      end

      store = JoobQ::RedisStore.instance
      found = KeyspaceMigrate.found_lists(store.redis)
      names = (JoobQ.queues.keys + options.queues + (options.all_found ? found : [] of String)).uniq!
      moves = JoobQ::Keyspace.legacy_keys(store.redis, names)
      left = found - names
      if options.dry_run
        keyspace_dry_run(store, moves, left, stdout)
      else
        keyspace_move(store, names, moves, left, options, stdout, stderr)
      end
    rescue ex
      stderr.puts "Not migrated: #{ex.message || ex.class.name}."
      1
    end

    private def self.keyspace_dry_run(store : JoobQ::RedisStore, moves : Array({String, String}), left : Array(String), stdout : IO) : Int32
      stdout.puts "Dry run: nothing is moved or renamed."
      if moves.empty?
        stdout.puts "Nothing to migrate."
      else
        stdout.puts "Would move #{moves.size} key#{"s" unless moves.size == 1}:\n#{keyspace_listing(moves.map { |old, new| "#{old.inspect} -> #{new.inspect}" }, quote: false)}"
      end
      stdout.puts "Lists that are not named and would stay (add --queue NAME or --all-found, or --leave-unnamed to leave them on purpose):\n#{keyspace_listing(left)}" unless left.empty?
      live = KeyspaceMigrate.live_owners(store)
      stdout.puts "JoobQ workers with a live heartbeat (a real run is refused until they stop): #{keyspace_names(live.to_a.sort)}" unless live.empty?
      leases = KeyspaceMigrate.leases(store.redis)
      stdout.puts "SDK leases: #{leases.open} open#{keyspace_until(leases)} (a real run is refused unless you pass --ignore-leases), #{leases.expired} expired (#{KeyspaceMigrate::EXPIRED_NOTE})." if leases.open > 0
      stdout.puts "SDK leases: #{leases.expired} expired (#{KeyspaceMigrate::EXPIRED_NOTE})." if leases.open == 0 && leases.expired > 0
      0
    end

    private def self.keyspace_names(names : Array(String)) : String
      names.map(&.inspect).join(", ")
    end

    private def self.keyspace_until(leases : KeyspaceMigrate::Leases) : String
      leases.latest.try { |at| ", the last until #{Time.unix_ms(at).to_utc.to_rfc3339}" } || ""
    end

    # Only JoobQ processes that start a queue leave a heartbeat; the server, the SDK workers and the Pro workers do not,
    # so what is refused here is what Redis shows, and the rest is for the operator to have stopped.
    private def self.keyspace_still_running(store : JoobQ::RedisStore, options : KeyspaceOptions, stdout : IO, stderr : IO) : Bool
      live = KeyspaceMigrate.live_owners(store)
      unless live.empty?
        stderr.puts "Not migrated: JoobQ workers are running (#{keyspace_names(live.to_a.sort)}). Stop them first. This check sees only JoobQ workers with a heartbeat: stop the server instances, the SDK workers and the Pro workers yourself."
        return true
      end
      leases = KeyspaceMigrate.leases(store.redis)
      if leases.open > 0 && !options.ignore_leases
        stderr.puts "Not migrated: SDK workers hold #{leases.open} open lease#{"s" unless leases.open == 1}#{keyspace_until(leases)} (#{Api::Resources::SdkGateway::LEASES}). Wait for them to expire or stop the SDK workers; expired leases are fine. --ignore-leases overrides this when the workers are gone."
        return true
      end
      stdout.puts "#{leases.expired} expired SDK lease#{"s" unless leases.expired == 1}: #{KeyspaceMigrate::EXPIRED_NOTE}." if leases.expired > 0
      false
    end

    private def self.keyspace_move(store : JoobQ::RedisStore, names : Array(String), moves : Array({String, String}), left : Array(String),
                                   options : KeyspaceOptions, stdout : IO, stderr : IO) : Int32
      # Lists that are not queues of the configuration and that nobody named or chose to leave: stop before anything moves, so a
      # script cannot go on to start a stack whose SDK queues are invisible, and there is no half-moved state to explain.
      if !left.empty? && options.undecided?
        stderr.puts "Not migrated: these lists may be queues of JoobQ 0.7 (SDK queues, engine queues) or another application's lists, and no one said which. Name them with --queue NAME, move them all with --all-found, or pass --leave-unnamed to leave them where they are:\n#{keyspace_listing(left)}"
        return 1
      end
      unless left.empty?
        stderr.puts "Left where they are, because they are not named (a queue of JoobQ 0.7, or another application's list):\n#{keyspace_listing(left)}"
      end
      if moves.empty?
        stdout.puts "Nothing to migrate."
        return 0
      end
      # A refusal happens before anything is written, audit log included: nothing was attempted.
      return 1 if keyspace_still_running(store, options, stdout, stderr)

      # The intent is recorded first, and nothing moves if it cannot be.
      unless audit("keyspace.migrate", JoobQ::Keys::PREFIX, "#{moves.size} keys to move", outcome: "pending")
        stderr.puts "Not migrated: the audit log could not be written."
        return 1
      end

      report = begin
        KeyspaceMigrate.migrator.call(names, store)
      rescue ex : JoobQ::KeyspaceMigrationError # a process started after the check: JoobQ moved nothing
        audit("keyspace.migrate", JoobQ::Keys::PREFIX, "refused: a process is running", outcome: "failure")
        stderr.puts "Not migrated: #{(ex.message || ex.class.name).inspect}."
        return 1
      rescue ex
        audit("keyspace.migrate", JoobQ::Keys::PREFIX, "interrupted (#{ex.class}): re-run, it is idempotent", outcome: "failure")
        stderr.puts "Migration interrupted (#{(ex.message || ex.class.name).inspect}); some keys may be partly moved, none are lost. Stop every process and run it again: it picks up where it stopped."
        return 1
      end
      audit("keyspace.migrate", JoobQ::Keys::PREFIX, "renamed #{report.renamed}, merged #{report.merged}, left #{report.skipped.size}", outcome: report.skipped.empty? ? "success" : "failure")
      stdout.puts "Moved to #{JoobQ::Keys::PREFIX}: renamed #{report.renamed}, merged #{report.merged}, left #{report.skipped.size}."
      return 0 if report.skipped.empty?

      stderr.puts "Left where they are, because the new name holds another kind of key:\n#{keyspace_listing(report.skipped)}"
      1
    end

    private def self.export_sdk_openapi(args : Array(String), stdout : IO, stderr : IO) : Int32
      output_path = args[1]? || "openapi/joobq-sdk.openapi.json"
      written = SdkGenerator.export_openapi(output_path)
      stdout.puts "Exported Polyglot SDK OpenAPI 3.1 specification to #{written}"
      0
    rescue ex
      stderr.puts "Failed to export OpenAPI spec: #{ex.message}"
      1
    end

    private def self.generate_sdks(args : Array(String), stdout : IO, stderr : IO) : Int32
      args, lang = take_option(args, "--lang")
      files = SdkGenerator.generate_all(only_lang: lang)
      stdout.puts "Generated #{files.size} SDK files across #{lang || SdkGenerator::LANGUAGES.join(", ")}."
      0
    rescue ex
      stderr.puts "Failed to generate SDKs: #{ex.message}"
      1
    end

    def self.license_status(stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      settings = Licensing::Settings.from_store
      verifier = Licensing::DeploymentVerifier.new(settings)
      payload = {
        eligible:        verifier.eligible?,
        status:          verifier.status,
        tier:            verifier.tier,
        active_users:    verifier.active_users_count,
        max_users:       verifier.max_users,
        max_deployments: verifier.max_deployments,
        sso_allowed:     verifier.sso_allowed?,
        paid_until:      verifier.paid_until.try(&.to_rfc3339),
        source:          verifier.source,
        issuer:          settings.issuer,
        deployment_id:   settings.client_id.to_s,
      }
      stdout.puts payload.to_json
      verifier.eligible? ? 0 : 1
    rescue ex : Licensing::Failure
      stderr.puts({error: ex.code, status: ex.http_status}.to_json)
      1
    rescue ex
      stderr.puts({error: ex.message.to_s}.to_json)
      1
    end

    def self.license_refresh(stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      settings = Licensing::Settings.from_store
      verifier = Licensing::DeploymentVerifier.new(settings)
      entitlement = verifier.heartbeat!
      audit("license.refresh", settings.client_id.to_s, "tier=#{entitlement.tier} status=#{entitlement.status}")
      stdout.puts({
        eligible:        entitlement.eligible,
        status:          entitlement.status,
        tier:            entitlement.tier,
        max_users:       entitlement.max_users,
        max_deployments: entitlement.max_deployments,
        sso_allowed:     entitlement.sso_allowed,
        paid_until:      entitlement.paid_until.try(&.to_rfc3339),
        source:          verifier.source,
      }.to_json)
      entitlement.eligible ? 0 : 1
    rescue ex : Licensing::Failure
      audit("license.refresh", "deployment", ex.code, outcome: "failure")
      stderr.puts({error: ex.code, status: ex.http_status}.to_json)
      1
    rescue ex
      stderr.puts({error: ex.message.to_s}.to_json)
      1
    end

    def self.doctor(stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      db_ok = begin
        JoobQUI.database_configured? && AccountRecord.count >= 0
      rescue
        false
      end
      redis_ok = begin
        JoobQ::RedisStore.instance.redis.ping == "PONG"
      rescue
        false
      end
      secret_ok = (ENV["SESSION_SECRET"]?.try(&.bytesize) || 0) >= 32
      license_ok = begin
        settings = Licensing::Settings.from_store
        Licensing::DeploymentVerifier.new(settings).eligible?
      rescue
        false
      end
      healthy = db_ok && redis_ok && secret_ok && license_ok
      stdout.puts({
        status:   healthy ? "ok" : "degraded",
        database: db_ok,
        redis:    redis_ok,
        session:  secret_ok,
        license:  license_ok,
      }.to_json)
      healthy ? 0 : 1
    end

    # Tasks run on the machine, with no sign-in: they are recorded as the actor `cli:<operating system user>`. False when
    # the row could not be written (it is logged); the caller decides whether that matters.
    private def self.audit(action : String, target : String, detail : String? = nil, outcome : String = "success") : Bool
      actor = "cli:#{ENV["USER"]?.presence || ENV["LOGNAME"]?.presence || "unknown"}"
      event = Api::AuditLog.sanitize(Api::AuditEvent.new(0_i64, Time.utc.to_unix_ms, actor, "", "local", action, target, detail, outcome, ""))
      AuditStore.new.write(event)
      true
    rescue ex
      Api::AuditLog::LOG.error(exception: ex) { "AUDIT EVENT LOST: could not write #{action} by the command line (#{outcome})" }
      false
    end

    # Asks twice, without echoing; nil when there is no terminal to ask on or the two answers differ.
    private def self.ask_password(stderr : IO) : String?
      return unless STDIN.tty?

      stderr.print "Password: "
      first = STDIN.noecho(&.gets)
      stderr.print "\nRepeat the password: "
      again = STDIN.noecho(&.gets)
      stderr.puts
      return first if first && first == again

      stderr.puts "The passwords differ."
      nil
    end
  end
end
