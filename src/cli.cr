require "io/console"
require "./api"

module JoobQUI
  # One-off tasks that run instead of the server, e.g. `bin/joobqui accounts:create ada@example.com ada`. They go
  # straight to the account system, so they work whatever `JOOBQUI_SIGNUP` says.
  module Cli
    USAGE = <<-TEXT
      Tasks (run instead of the server):
        accounts:create EMAIL USERNAME   create an account; the password is read from JOOBQUI_ACCOUNT_PASSWORD, or asked for
        invites:create [DAYS]            print a one-use sign-up invite code, valid for DAYS (1 to 365, default 7)
      TEXT

    # Anything shaped like `task:name` is meant as a task, so a typo is refused instead of starting the server.
    def self.task?(args : Array(String)) : Bool
      args.first?.try(&.includes?(':')) || false
    end

    # Runs the task named by the first argument and returns the process exit status.
    def self.run(args : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      case args.first?
      when "accounts:create" then create_account(args, stdout, stderr)
      when "invites:create"  then create_invite(args, stdout, stderr)
      else
        stderr.puts "Unknown task #{args.first?.inspect}.\n#{USAGE}"
        1
      end
    end

    private def self.create_account(args : Array(String), stdout : IO, stderr : IO) : Int32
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

      AccountService.new.create(email, username, password)
      stdout.puts "Created the account #{email.strip.downcase}."
      0
    rescue ex : AccountService::Error
      stderr.puts "Not created: #{ex.message}"
      1
    end

    private def self.create_invite(args : Array(String), stdout : IO, stderr : IO) : Int32
      days = args[1]? ? args[1].to_i? : 7
      unless days && days.in?(1..365)
        stderr.puts "invites:create takes a number of days from 1 to 365.\n#{USAGE}"
        return 1
      end

      stdout.puts Api::Invites.new(JoobQ::RedisStore.instance.redis).create(days.days)
      stderr.puts "That code works once, for #{days} day#{"s" unless days == 1}. Sign-up needs JOOBQUI_SIGNUP=invite to ask for it."
      0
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
