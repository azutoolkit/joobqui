require "spec"
require "http"
require "../../src/utils/client_ip"

private def headers(name : String, value : String) : HTTP::Headers
  HTTP::Headers{name => value}
end

describe JoobQUI::ClientIp do
  around_each do |example|
    saved = JoobQUI::ClientIp.proxies
    JoobQUI::ClientIp.proxies = 1
    example.run
  ensure
    JoobQUI::ClientIp.proxies = saved.not_nil!
  end

  it "takes a single-value header as the caller's address" do
    JoobQUI::ClientIp.from(headers("Fly-Client-IP", "203.0.113.7"), "Fly-Client-IP").should eq("203.0.113.7")
    JoobQUI::ClientIp.from(headers("X-Real-IP", "2001:db8::1"), "X-Real-IP").should eq("2001:db8::1")
  end

  it "takes the entry the trusted proxy appended to X-Forwarded-For, not the one the caller wrote first" do
    forged = headers("X-Forwarded-For", "1.2.3.4, 10.0.0.9")
    JoobQUI::ClientIp.from(forged, "X-Forwarded-For").should eq("10.0.0.9")
    JoobQUI::ClientIp.from(forged, "x-forwarded-for").should eq("10.0.0.9")
    JoobQUI::ClientIp.from(headers("X-Forwarded-For", "203.0.113.7"), "X-Forwarded-For").should eq("203.0.113.7")
  end

  it "counts the declared number of proxies from the right" do
    JoobQUI::ClientIp.proxies = 2
    chain = headers("X-Forwarded-For", "9.9.9.9, 203.0.113.7, 10.0.0.9")
    JoobQUI::ClientIp.from(chain, "X-Forwarded-For").should eq("203.0.113.7")
    JoobQUI::ClientIp.from(headers("X-Forwarded-For", "203.0.113.7"), "X-Forwarded-For").should be_nil # fewer hops than proxies
  end

  it "does not trust a multi-value answer from a header that should hold one address" do
    JoobQUI::ClientIp.from(headers("X-Real-IP", "1.2.3.4, 10.0.0.9"), "X-Real-IP").should be_nil
  end

  it "takes only an IP address, and nothing without a header name or value" do
    JoobQUI::ClientIp.from(headers("X-Real-IP", "not-an-address"), "X-Real-IP").should be_nil
    JoobQUI::ClientIp.from(HTTP::Headers.new, "X-Real-IP").should be_nil
    JoobQUI::ClientIp.from(headers("X-Real-IP", "203.0.113.7"), nil).should be_nil
  end

  it "returns one form of an address, so a host is one bucket" do
    JoobQUI::ClientIp.from(headers("X-Real-IP", "::ffff:203.0.113.7"), "X-Real-IP").should eq("203.0.113.7")
    JoobQUI::ClientIp.from(headers("X-Real-IP", "2001:DB8::1"), "X-Real-IP").should eq("2001:db8::1")
  end

  it "warns about a proxy count it cannot use, and only then" do
    JoobQUI::ClientIp.count_warning(nil).should be_nil
    JoobQUI::ClientIp.count_warning("").should be_nil
    JoobQUI::ClientIp.count_warning("1").should be_nil
    JoobQUI::ClientIp.count_warning("3").should be_nil
    {"0", "11", "2x"}.each { |bad| JoobQUI::ClientIp.count_warning(bad).not_nil!.should contain("JOOBQUI_TRUSTED_PROXIES") }
  end

  it "reads the proxy count from the environment value, defaulting to one" do
    JoobQUI::ClientIp.count("2").should eq(2)
    {nil, "", "0", "-1", "x", "11"}.each { |bad| JoobQUI::ClientIp.count(bad).should eq(1) }
  end
end
