require "spec"
require "file_utils"
require "socket"

# A disposable TLS Redis for the specs: a throwaway CA (one day) in a fresh temporary directory, and two
# `redis-server`s on 127.0.0.1 whose certificates that CA signed. `right` is issued for localhost and 127.0.0.1,
# `wrong` for redis.invalid: both chains are valid, only the name differs. Nothing here touches the shared spec Redis.
#
# When openssl or a TLS-capable redis-server is missing, `TlsRedis.fixture` marks the example pending; with
# JOOBQUI_REQUIRE_TLS_REDIS=1 it fails it instead, so a run cannot pass by skipping.
module TlsRedis
  record Server, port : Int32, process : Process
  record Fixture, ca : String, right : Server, wrong : Server

  @@dir : String?
  @@fixture : Fixture?
  @@reason : String?
  @@servers = [] of Process

  def self.start : Nil
    @@fixture = build
  rescue ex
    @@reason = ex.message
  end

  def self.stop : Nil
    @@servers.each { |process| process.terminate rescue nil }
    deadline = Time.instant + 2.seconds
    @@servers.each do |process|
      until process.terminated? || Time.instant >= deadline
        sleep 20.milliseconds
      end
      process.signal(Signal::KILL) rescue nil unless process.terminated?
      process.wait rescue nil
    end
    @@servers.clear
    @@dir.try { |dir| FileUtils.rm_rf(dir) }
    @@dir = @@fixture = nil
  end

  # The running servers, or the example ends here: pending, or failed when the environment requires them.
  def self.fixture(env = ENV) : Fixture
    @@fixture || unavailable!(@@reason || "not started", env)
  end

  def self.unavailable!(reason : String, env = ENV) : NoReturn
    message = "TLS redis-server not available: #{reason}"
    ::fail(message) if env["JOOBQUI_REQUIRE_TLS_REDIS"]? == "1"
    ::pending!(message)
  end

  private def self.build : Fixture
    {"openssl", "redis-server"}.each do |tool|
      raise "#{tool} is not installed" unless Process.find_executable(tool)
    end
    dir = @@dir = File.join(Dir.tempdir, "joobqui-tls-redis-#{Random::Secure.hex(6)}")
    Dir.mkdir(dir, 0o700)
    ca = File.join(dir, "ca.crt")
    openssl dir, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "ca.key", "-out", "ca.crt",
      "-days", "1", "-subj", "/CN=JoobQUI spec CA",
      "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign"
    right = certificate(dir, "right", "localhost", "DNS:localhost,IP:127.0.0.1")
    wrong = certificate(dir, "wrong", "redis.invalid", "DNS:redis.invalid")
    Fixture.new(ca, server(dir, right, ca), server(dir, wrong, ca))
  end

  private def self.certificate(dir : String, name : String, cn : String, names : String) : String
    File.write(File.join(dir, "#{name}.ext"), "subjectAltName=#{names}\nextendedKeyUsage=serverAuth\n")
    openssl dir, "req", "-newkey", "rsa:2048", "-nodes", "-keyout", "#{name}.key", "-out", "#{name}.csr", "-subj", "/CN=#{cn}"
    openssl dir, "x509", "-req", "-in", "#{name}.csr", "-CA", "ca.crt", "-CAkey", "ca.key", "-CAcreateserial",
      "-out", "#{name}.crt", "-days", "1", "-extfile", "#{name}.ext"
    File.join(dir, name)
  end

  private def self.openssl(dir : String, *args : String) : Nil
    error = IO::Memory.new
    status = Process.run("openssl", args.to_a, chdir: dir, error: error)
    raise "openssl #{args.first} failed: #{error.to_s.lines.first?}" unless status.success?
  end

  private def self.server(dir : String, base : String, ca : String) : Server
    port = free_port
    log = File.open("#{base}.log", "w")
    process = Process.new("redis-server", ["--port", "0", "--tls-port", port.to_s, "--bind", "127.0.0.1",
                                           "--tls-cert-file", "#{base}.crt", "--tls-key-file", "#{base}.key",
                                           "--tls-ca-cert-file", ca, "--tls-auth-clients", "no",
                                           "--save", "", "--appendonly", "no"], chdir: dir, output: log, error: log)
    log.close
    @@servers << process
    wait_for(process, port, "#{base}.log")
    Server.new(port, process)
  end

  private def self.free_port : Int32
    TCPServer.open("127.0.0.1", 0, &.local_address.port)
  end

  # Up when the process is alive and its TLS port takes a TCP connection (within 5 s).
  private def self.wait_for(process : Process, port : Int32, log : String) : Nil
    deadline = Time.instant + 5.seconds
    while Time.instant < deadline
      raise "redis-server exited: #{File.read(log).lines.last?}" if process.terminated?
      begin
        TCPSocket.new("127.0.0.1", port, connect_timeout: 0.2.seconds).close
        return
      rescue Socket::Error | IO::TimeoutError
        sleep 50.milliseconds
      end
    end
    raise "redis-server did not listen on #{port} within 5 s"
  end
end
