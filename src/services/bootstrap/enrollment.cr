require "base64"
require "random/secure"
require "../bootstrap"
require "./connector"

module JoobQUI::Bootstrap
  # Connecting without the wizard: with an enrollment token from the environment (unattended installs) or from the
  # command line (`joobqui-selfhosted connect`, device code). Both save the licence and the installation key in the
  # bootstrap file, as the wizard does. Standard library only, like the wizard.
  module Enrollment
    TOKEN_ENV = "JOOBQUI_ENROLLMENT_TOKEN"
    # Replicas sharing one data volume connect once: the first takes the store's lock, the others find its licence.
    LOCK_FILE = Store::LOCK_FILE

    # The address the licence is issued for: `JOOBQUI_PUBLIC_URL` from the environment or what the wizard saved.
    def self.public_url(env : Hash(String, String) | ENV.class, document : Document?) : String?
      env["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence) || document.try(&.values["JOOBQUI_PUBLIC_URL"]?.try(&.strip.presence))
    end

    # Connects with *token* and saves what the server needs to start: the licence, the installation key, the secrets it
    # generates for itself (unless the environment sets them) and the public address. When another process sharing the
    # data directory connected meanwhile (its licence is not *previous_license*), that one is kept and the token is not
    # used. Raises `Connector::Refused` or `Invalid`.
    def self.enroll(store : Store, connector : Connector, token : String, origin : String, name : String,
                    env : Hash(String, String) | ENV.class, previous_license : String? = nil) : Document
      locked(store) do
        current = store.load
        if (saved = current) && (license = saved.license) && license != previous_license
          next saved
        end
        seed = current.try(&.installation_seed) || Random::Secure.random_bytes(32)
        connected = connector.enroll(token, origin, name, connector.public_key(seed))
        values = current.try(&.values.dup) || {} of String => String
        Bootstrap.secrets_to_generate(env).each { |key, value| values[key] ||= value }
        values["JOOBQUI_PUBLIC_URL"] ||= connected.origin unless Bootstrap.set?(env, "JOOBQUI_PUBLIC_URL")
        store.save(values, connected.license_key, Base64.strict_encode(seed))
      end
    end

    # `joobqui-selfhosted connect [--url https://...] [--reconnect]`: the device-code connect without a browser on this
    # host. Prints the code and the link, waits for the admin to approve it on the portal, saves the licence.
    def self.connect_command(args : Array(String), store : Store, connector : Connector, env : Hash(String, String) | ENV.class,
                             stdout : IO = STDOUT, stderr : IO = STDERR,
                             pause : Proc(Time::Span, Nil)? = nil) : Int32
      document = store.load
      url = option(args, "--url") || public_url(env, document)
      unless url
        stderr.puts "ERROR: give the public https address the console is opened at: joobqui-selfhosted connect --url https://jobs.example.com (or set JOOBQUI_PUBLIC_URL)."
        return 2
      end
      if document.try(&.license) && !args.includes?("--reconnect")
        stderr.puts "This server is already connected to JoobQ. Run it with --reconnect to connect it again (the server at this address gets new credentials)."
        return 1
      end
      seed = document.try(&.installation_seed) || Random::Secure.random_bytes(32)
      authorization = connector.authorize(url, env["JOOBQUI_DEPLOYMENT_NAME"]? || "", connector.public_key(seed))
      DeviceSession.announce(authorization, stdout)
      stdout.puts "Waiting for the code to be approved (Ctrl-C to stop)..."
      stdout.flush
      session = DeviceSession.new(connector, authorization, url, seed, pause)
      connected = nil.as(Connector::Connected?)
      session.run do |result|
        keep_license(store, result.license_key, seed)
        connected = result
      end
      if result = connected
        name = result.organization_name.presence || result.organization_id
        stdout.puts "Connected to JoobQ (organization #{name}, #{result.tier} licence). The licence is saved in #{store.path}."
        return 0
      end
      stderr.puts(case session.status
      when "denied"  then "The code was denied on the portal. Run connect again for a new code."
      when "expired" then "The code expired before it was approved. Run connect again for a new code."
      else                "Connecting to JoobQ failed (#{session.error || session.status})."
      end)
      1
    rescue ex : Connector::Refused
      stderr.puts "ERROR: connecting to JoobQ failed: #{ex.message} (#{ex.code})"
      1
    rescue ex : Invalid
      stderr.puts "ERROR: #{ex.message}"
      1
    end

    # `joobqui-selfhosted disconnect --yes [--force]`: disables this server's deployment on the portal (with its own
    # credentials, signed when it has an installation key) and forgets the saved licence; the server then needs to
    # connect again. With `--force` the licence is forgotten even when the portal answers 401 or 404 (already disabled,
    # credentials replaced, unknown deployment).
    def self.disconnect_command(args : Array(String), store : Store, connector : Connector, stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      unless store.load.try(&.license)
        stderr.puts "This server is not connected to JoobQ."
        return 1
      end
      unless args.includes?("--yes")
        stderr.puts "Disconnecting disables this server on the JoobQ portal and removes its licence here: the console stops being licensed. Run it again with --yes to go ahead."
        return 2
      end
      case disconnect(store, connector, force: args.includes?("--force"))
      in Disconnected::Disabled
        stdout.puts "Disconnected from JoobQ. Connect again with: joobqui-selfhosted connect"
      in Disconnected::Forced
        stdout.puts "The portal did not accept the disconnect; the licence was removed from this server anyway (--force). If the server is still listed on the licensing page, disable it there."
      in Disconnected::NotConnected
        stderr.puts "This server is not connected to JoobQ."
        return 1
      end
      0
    rescue ex : Connector::Refused
      stderr.puts "ERROR: disconnecting failed: #{ex.message} (#{ex.code}). The licence is kept#{ex.forceable? ? "; --force removes it anyway" : ""}."
      1
    rescue ex : Invalid
      stderr.puts "ERROR: #{ex.message}"
      1
    end

    enum Disconnected
      # The portal disabled the deployment and the licence was removed here.
      Disabled
      # The portal answered 401 or 404 (already disabled, credentials replaced, unknown) and *force* removed it anyway.
      Forced
      NotConnected
    end

    # Disables this server's deployment on the portal (with its own credentials, signed when it has an installation key)
    # and forgets the saved licence. The command line (`disconnect --yes`) and the console's Licence card both come here.
    # Raises `Connector::Refused` (the licence is kept) unless *force* and the refusal is `forceable?` (401 or 404, never
    # a clock the portal finds off: that is fixed on this host, and forgetting the licence would not help).
    def self.disconnect(store : Store, connector : Connector, force : Bool = false) : Disconnected
      document = store.load
      license = document.try(&.license)
      return Disconnected::NotConnected unless document && license
      begin
        connector.disconnect(license, document.installation_seed)
      rescue ex : Connector::Refused
        raise ex unless force && ex.forceable?
        forget_license(store, license)
        return Disconnected::Forced
      end
      forget_license(store, license)
      Disconnected::Disabled
    end

    # Saves *license_key* and the installation key of *seed* beside what was saved before, under the store's lock (the
    # portal has registered the deployment already: its secret exists nowhere else).
    def self.keep_license(store : Store, license_key : String, seed : Bytes) : Document
      locked(store) do
        current = store.load
        store.save(current.try(&.values) || {} of String => String, license_key, Base64.strict_encode(seed))
      end
    end

    # Removes the saved licence, unless another process sharing the volume saved a different one meanwhile.
    private def self.forget_license(store : Store, license : String) : Nil
      locked(store) do
        current = store.load || next Document.new({} of String => String)
        next current unless current.license == license
        store.save(current.values, nil)
      end
    end

    private def self.option(args : Array(String), name : String) : String?
      if index = args.index(name)
        return args[index + 1]?
      end
      args.find(&.starts_with?("#{name}=")).try(&.lchop("#{name}="))
    end

    private def self.locked(store : Store, & : -> Document) : Document
      store.locked { yield }
    end
  end
end
