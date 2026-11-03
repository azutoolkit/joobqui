require "spec"
require "file_utils"
require "../config/initializers/redis/config"

private def parse(env : Hash(String, String)) : JoobQUI::RedisConfig
  JoobQUI::RedisConfig.from_env(env)
end

private def invalid(env : Hash(String, String)) : String
  expect_raises(JoobQUI::RedisConfig::Invalid) { parse(env) }.message.to_s
end

describe JoobQUI::RedisConfig do
  it "defaults to a plain connection to localhost" do
    config = parse({} of String => String)
    {config.host, config.port, config.user, config.password, config.database, config.tls, config.tls_verify}.should eq({"localhost", 6379, nil, nil, nil, false, true})
    config.extended?.should be_false
    config.ssl_context.should be_nil
  end

  it "reads the host, port and password variables JoobQ reads too" do
    config = parse({"REDIS_HOST" => "cache.internal", "REDIS_PORT" => "6390", "REDIS_PASS" => "s3cret"})
    {config.host, config.port, config.password}.should eq({"cache.internal", 6390, "s3cret"})
    config.extended?.should be_false # nothing JoobQ's own store lacks
  end

  it "treats empty variables as unset" do
    parse({"REDIS_HOST" => "", "REDIS_URL" => "  ", "REDIS_TLS" => "", "REDIS_PASS" => ""}).describe.should eq("localhost:6379, plain")
  end

  it "parses a URL with a user, a password, a port and a database" do
    config = parse({"REDIS_URL" => "redis://alice:pw@redis.example.com:6380/3"})
    {config.host, config.port, config.user, config.password, config.database, config.tls}.should eq({"redis.example.com", 6380, "alice", "pw", 3, false})
    config.extended?.should be_true
  end

  it "counts a URL with only a host as extended: JoobQ's own store reads no REDIS_URL, so one must be installed for it" do
    config = parse({"REDIS_URL" => "redis://pw:secret@cache.internal:6400"})
    {config.host, config.port, config.password}.should eq({"cache.internal", 6400, "secret"})
    config.extended?.should be_true
    parse({"REDIS_HOST" => "cache.internal"}).extended?.should be_false # JoobQ reads this one itself
  end

  it "takes rediss:// as TLS, verified" do
    config = parse({"REDIS_URL" => "rediss://redis.example.com"})
    {config.tls, config.tls_verify, config.port, config.database}.should eq({true, true, 6379, nil})
    config.ssl_context.should_not be_nil
  end

  it "decodes a password written percent-encoded" do
    encoded = URI.encode_path_segment("p@ss/w:rd#?%+ &é")
    config = parse({"REDIS_URL" => "redis://bob:#{encoded}@host:6379"})
    config.password.should eq("p@ss/w:rd#?%+ &é")
    config.user.should eq("bob")
  end

  it "takes a password with URL characters as it is from REDIS_PASS, which wins over the URL" do
    config = parse({"REDIS_URL" => "redis://bob:fromurl@host", "REDIS_PASS" => "p@ss/w:rd#?%"})
    config.password.should eq("p@ss/w:rd#?%")
  end

  it "lets the single variables override the URL" do
    config = parse({"REDIS_URL" => "redis://old:oldpw@old-host:1111/2", "REDIS_HOST" => "new-host", "REDIS_PORT" => "2222", "REDIS_USER" => "new", "REDIS_PASS" => "newpw"})
    {config.host, config.port, config.user, config.password, config.database}.should eq({"new-host", 2222, "new", "newpw", 2})
  end

  it "turns TLS on with REDIS_TLS, and accepts the usual spellings" do
    %w[true TRUE 1 yes on].each { |word| parse({"REDIS_TLS" => word}).tls.should be_true }
    %w[false 0 no off].each { |word| parse({"REDIS_TLS" => word}).tls.should be_false }
    %w[false 0 no off].each { |word| parse({"REDIS_TLS_VERIFY" => word}).tls_verify.should be_false }
  end

  it "does not verify the server only when asked not to, and says so" do
    config = parse({"REDIS_TLS" => "true", "REDIS_TLS_VERIFY" => "false"})
    config.ssl_context.not_nil!.verify_mode.should eq(OpenSSL::SSL::VerifyMode::NONE)
    config.describe.should contain("NOT verified")

    verified = parse({"REDIS_TLS" => "true"})
    verified.ssl_context.not_nil!.verify_mode.should eq(OpenSSL::SSL::VerifyMode::PEER)
    verified.describe.should contain("verified")
  end

  it "reads a unix socket URL, with an optional database" do
    config = parse({"REDIS_URL" => "unix:///var/run/redis.sock?db=2"})
    {config.unixsocket, config.database, config.extended?}.should eq({"/var/run/redis.sock", 2, true})
  end

  it "accepts a CA file that exists, only with TLS" do
    path = File.tempname("ca", ".pem")
    File.write(path, "not read until a connection is made")
    begin
      parse({"REDIS_TLS" => "true", "REDIS_CA_FILE" => path}).ca_file.should eq(path)
      invalid({"REDIS_CA_FILE" => path}).should contain("TLS is off")
    ensure
      File.delete(path)
    end
  end

  describe "invalid values" do
    it "name the variable that is wrong" do
      invalid({"REDIS_PORT" => "abc"}).should eq(%(REDIS_PORT must be a whole number, not "abc"))
      invalid({"REDIS_PORT" => "0"}).should contain("outside 1 to 65535")
      invalid({"REDIS_PORT" => "70000"}).should contain("outside 1 to 65535")
      invalid({"REDIS_TLS" => "maybe"}).should eq(%(REDIS_TLS must be true or false, not "maybe"))
      invalid({"REDIS_TLS" => "true", "REDIS_TLS_VERIFY" => "2"}).should contain("REDIS_TLS_VERIFY")
      invalid({"REDIS_URL" => "redis://host/notanumber"}).should contain("REDIS_URL database")
      invalid({"REDIS_URL" => "redis://host/-1"}).should contain("cannot be negative")
      invalid({"REDIS_URL" => "unix:///x.sock?db=x"}).should contain("REDIS_URL db")
    end

    it "refuse a CA file that is missing, and combinations that contradict each other" do
      invalid({"REDIS_TLS" => "true", "REDIS_CA_FILE" => "/nonexistent/ca.pem"}).should contain("not a readable file")
      invalid({"REDIS_URL" => "rediss://host", "REDIS_TLS" => "false"}).should contain("rediss://")
      invalid({"REDIS_URL" => "unix:///x.sock", "REDIS_TLS" => "true"}).should contain("unix socket cannot use TLS")
    end

    it "never repeat the URL, and so never its password" do
      secret = "hunter2-very-secret"
      [
        "http://user:#{secret}@host",
        "user:#{secret}@host",
        "redis://user:#{secret}@",
        "redis://user:#{secret}@host:notaport",
        "redis://user:#{secret}@host:99999999999999",
        "unix://",
      ].each do |url|
        message = begin
          parse({"REDIS_URL" => url}).describe # some of these parse; none may print the secret
        rescue ex : JoobQUI::RedisConfig::Invalid
          ex.message.to_s
        end
        message.should_not contain(secret), url
      end
    end
  end

  describe "what may be logged" do
    it "never includes the password, in describe, to_s or inspect" do
      config = parse({"REDIS_URL" => "rediss://alice:hunter2@host:6380/1"})
      [config.describe, config.to_s, config.inspect, "#{config}", config.pretty_inspect].each do |text|
        text.should_not contain("hunter2")
      end
      config.describe.should eq("host:6380, db 1, user alice, password set, tls, verified")
    end
  end
end
