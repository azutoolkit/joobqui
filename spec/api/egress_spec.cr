require "./alerts_support"

private def ip(text : String) : Socket::IPAddress
  Socket::IPAddress.new(text, 0)
end

# Names go to a public address unless the spec asks for real resolution (needed to reach the local receiver).
private def egress(resolver : AlertSpec::Notify::Egress::Resolver? = nil, allow_private = false, deadline = 15.seconds)
  resolver ||= allow_private ? ->(host : String) { AlertSpec::Notify::Egress.resolve(host) } : AlertSpec.public_resolver
  AlertSpec::Notify::Egress.new(allow_private, resolver, deadline)
end

describe JoobQUI::Api::Notifications::Egress do
  it "knows which addresses are inside the network, in both IP versions and when IPv4 is wrapped in IPv6" do
    internal = %w[127.0.0.1 127.1.2.3 10.0.0.1 10.255.255.255 172.16.0.1 172.31.255.255 192.168.0.1 169.254.169.254 100.64.0.1
      100.127.255.255 0.0.0.0 192.0.0.1 198.18.0.1 224.0.0.1 255.255.255.255 ::1 :: fe80::1 fc00::1 fd12:3456::1 ff02::1
      ::ffff:10.0.0.1 ::ffff:127.0.0.1 ::ffff:169.254.169.254 64:ff9b::a00:1 2002:a00:1::1 fec0::1]
    external = %w[8.8.8.8 1.1.1.1 93.184.216.34 172.15.255.255 172.32.0.1 100.63.255.255 100.128.0.1 169.253.1.1
      2606:4700:4700::1111 2001:4860:4860::8888 ::ffff:8.8.8.8]

    internal.each { |text| AlertSpec::Notify::Egress.internal?(ip(text)).should(be_true, "#{text} should be internal") }
    external.each { |text| AlertSpec::Notify::Egress.internal?(ip(text)).should(be_false, "#{text} should be external") }
  end

  it "refuses what is not https, carries credentials, or has no host" do
    check = ->(url : String) { egress.check(url) }

    expect_raises(AlertSpec::Notify::Refused, /https/) { check.call("http://hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused, /https/) { check.call("ftp://hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused) { check.call("hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused, /user name/) { check.call("https://user:pass@hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused, /spaces/) { check.call("https://hooks.example.com/a b") }
    check.call("https://hooks.example.com/x")[1].should eq([AlertSpec::PUBLIC_IP])
  end

  it "refuses private, loopback and link-local destinations, however they are written" do
    real = ->(host : String) { AlertSpec::Notify::Egress.resolve(host) }
    urls = [
      "https://127.0.0.1/hook", "https://localhost/hook", "https://[::1]/hook", "https://10.0.0.5/hook", "https://192.168.1.10/hook",
      "https://172.20.0.1/hook", "https://169.254.169.254/latest/meta-data", "https://[fe80::1]/hook", "https://[::ffff:127.0.0.1]/hook",
      "https://0.0.0.0/hook", "https://2130706433/hook", "https://0x7f.1/hook", "https://127.1/hook",
    ]
    urls.each do |url|
      expect_raises(AlertSpec::Notify::Refused) { egress(real).check(url) }
    end
  end

  it "refuses a public-looking name that resolves to the inside, or to both, or to nothing" do
    expect_raises(AlertSpec::Notify::Refused, /inside the network/) { egress(->(_h : String) { [ip("10.0.0.5")] }).check("https://hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused, /inside the network/) { egress(->(_h : String) { [AlertSpec::PUBLIC_IP, ip("169.254.169.254")] }).check("https://hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused, /does not resolve/) { egress(->(_h : String) { [] of Socket::IPAddress }).check("https://hooks.example.com/x") }
    expect_raises(AlertSpec::Notify::Refused, /does not resolve/) { egress(->(_h : String) { raise "no such host" }).check("https://hooks.example.com/x") }
  end

  it "allows internal hosts and plain http only when told to" do
    real = ->(host : String) { AlertSpec::Notify::Egress.resolve(host) }
    egress(real, allow_private: true).check("http://127.0.0.1:9000/hook")[0].host.should eq("127.0.0.1")
    egress(real, allow_private: true).check("https://10.0.0.5/hook")
  end

  it "reads JOOBQUI_ALLOW_PRIVATE_WEBHOOKS" do
    previous = ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"]?
    begin
      ENV.delete("JOOBQUI_ALLOW_PRIVATE_WEBHOOKS")
      AlertSpec::Notify::Egress.new.allow_private?.should be_false
      ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"] = "true"
      AlertSpec::Notify::Egress.new.allow_private?.should be_true
      ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"] = "yes"
      AlertSpec::Notify::Egress.new.allow_private?.should be_false
    ensure
      previous ? (ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"] = previous) : ENV.delete("JOOBQUI_ALLOW_PRIVATE_WEBHOOKS")
    end
  end

  describe "calling a destination" do
    it "posts the body with the headers and returns the status" do
      receiver = AlertSpec::Receiver.new
      begin
        headers = HTTP::Headers{"X-Test" => "1"}
        egress(allow_private: true).post(receiver.url("/a?b=c"), %({"x":1}), headers).should eq(200)
        hit = receiver.hits.first
        hit.path.should eq("/a")
        hit.body.should eq(%({"x":1}))
        hit.headers["X-Test"].should eq("1")
      ensure
        receiver.close
      end
    end

    it "does not follow a redirect" do
      receiver = AlertSpec::Receiver.new
      receiver.statuses = [302]
      begin
        error = expect_raises(AlertSpec::Notify::DeliveryFailed) { egress(allow_private: true).post(receiver.url, "{}", HTTP::Headers.new) }
        error.retry?.should be_false
        error.http_status.should eq(302)
        receiver.hits.size.should eq(1)
      ensure
        receiver.close
      end
    end

    it "marks server errors and rate limits as worth retrying, other refusals as not" do
      receiver = AlertSpec::Receiver.new
      receiver.statuses = [503, 429, 404]
      begin
        results = 3.times.map do
          expect_raises(AlertSpec::Notify::DeliveryFailed) { egress(allow_private: true).post(receiver.url, "{}", HTTP::Headers.new) }.retry?
        end.to_a
        results.should eq([true, true, false])
      ensure
        receiver.close
      end
    end

    it "gives up on a destination that does not answer in time, and on one that cannot be reached" do
      receiver = AlertSpec::Receiver.new
      receiver.delay = 2.seconds
      begin
        started = Time.instant
        expect_raises(AlertSpec::Notify::DeliveryFailed, /in time/) { egress(allow_private: true, deadline: 200.milliseconds).post(receiver.url, "{}", HTTP::Headers.new) }
        (Time.instant - started).should be < 1.5.seconds
      ensure
        receiver.close
      end

      closed = AlertSpec::Receiver.new
      url = closed.url
      closed.close
      expect_raises(AlertSpec::Notify::DeliveryFailed, /could not be reached/) { egress(allow_private: true).post(url, "{}", HTTP::Headers.new) }
    end

    it "refuses before connecting when the destination is inside the network" do
      receiver = AlertSpec::Receiver.new
      begin
        expect_raises(AlertSpec::Notify::Refused) { egress(->(host : String) { AlertSpec::Notify::Egress.resolve(host) }).post("https://127.0.0.1:#{receiver.port}/x", "{}", HTTP::Headers.new) }
        receiver.hits.should be_empty
      ensure
        receiver.close
      end
    end
  end
end
