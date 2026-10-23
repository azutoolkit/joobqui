require "io/console"
require "./api"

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
        invites:create [DAYS] [--role ROLE]            print a one-use sign-up invite code, valid for DAYS (1 to 365, default 7);
                                                       the account made with it gets ROLE (default viewer)
      TEXT

    # Anything shaped like `task:name` is meant as a task, so a typo is refused instead of starting the server.
    def self.task?(args : Array(String)) : Bool
      args.first?.try(&.includes?(':')) || false
    end

    # Runs the task named by the first argument and returns the process exit status.
    def self.run(args : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      args, role_name = take_option(args, "--role")
      role = Api::Role.from_wire?(role_name) if role_name
      if role_name && role.nil?
        stderr.puts "Unknown role #{role_name.inspect}: use viewer, operator or admin."
        return 1
      end

      case args.first?
      when "accounts:create" then create_account(args, role, stdout, stderr)
      when "accounts:role"   then change_role(args, stdout, stderr)
      when "invites:create"  then create_invite(args, role, stdout, stderr)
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

      was = account.role
      AccountService.new.update(account.id.not_nil!, {:role => role.wire})
      audit("account.role", account.email, "#{was} -> #{role.wire}")
      stdout.puts "#{account.email} is now #{role.wire}; its sessions have ended."
      0
    rescue ex : Redis::Error
      stderr.puts "The role was changed, but Redis could not end the account's sessions (#{ex.message}); run the same command again once Redis is back."
      1
    rescue ex : AccountService::Error
      audit("account.role", email.to_s.strip.downcase, outcome: "failure")
      stderr.puts "Not changed: #{ex.message}"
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

    # Tasks run on the machine, with no sign-in: they are recorded as the actor `cli`.
    private def self.audit(action : String, target : String, detail : String? = nil, outcome : String = "success") : Nil
      AuditStore.new.record("cli", "", "local", action, target, detail, outcome)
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
