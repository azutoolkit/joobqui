require "../../src/joobqui"
require "spec"

private def hrefs(html : String) : Array(String)
  html.scan(/href="([^"]*)"/).map(&.[1])
end

private def with_public_url(value : String?, &)
  before = ENV["JOOBQUI_PUBLIC_URL"]?
  value ? (ENV["JOOBQUI_PUBLIC_URL"] = value) : ENV.delete("JOOBQUI_PUBLIC_URL")
  yield
ensure
  before ? (ENV["JOOBQUI_PUBLIC_URL"] = before) : ENV.delete("JOOBQUI_PUBLIC_URL")
end

private ALLOWED = ["https://www.joobq.io/terms", "https://www.joobq.io/privacy", "https://www.joobq.io/docs/quickstart.html",
                   JoobQUI::EmailService::CONTACT]

private def bodies : Array(String)
  [JoobQUI::EmailService.new.build_welcome_body("ada")]
end

describe JoobQUI::EmailService do
  it "links only to pages that exist: the website, the contact address and this server's console" do
    with_public_url("https://queues.example.com/") do
      links = bodies.flat_map { |body| hrefs(body) }
      links.should_not be_empty
      links.each do |link|
        fail "unexpected link #{link}" unless ALLOWED.includes?(link) || link == "https://queues.example.com/ui/"
      end
      ALLOWED.each { |link| links.should contain(link) }
      links.should contain("https://queues.example.com/ui/")
      links.none?(&.starts_with?("https://joobq.io/")).should be_true
    end
  end

  it "sends no one to plans, prices or a portal: the welcome mail links to nothing to pay for" do
    with_public_url("https://queues.example.com/") do
      body = bodies.join
      hrefs(body).none? { |link| link.includes?("pricing") || link.includes?("app.joobq.io") }.should be_true
      body.downcase.should_not match(/view plans|subscription|licen[cs]e portal/)
    end
  end

  it "leaves the console link out when the server's public address is not known" do
    with_public_url(nil) do
      JoobQUI::EmailService.console_url.should be_nil
      links = bodies.flat_map { |body| hrefs(body) }
      links.each do |link|
        fail "unexpected link #{link}" unless ALLOWED.includes?(link)
      end
      bodies.join.includes?("Open the console").should be_false
    end
  end

  it "escapes the public address and leaves out one that is not an http(s) URL" do
    with_public_url(%(https://queues.example.com/"><script>)) do
      body = JoobQUI::EmailService.new.build_welcome_body("ada")
      body.includes?("<script>").should be_false
      hrefs(body).none?(&.includes?("<")).should be_true
    end
    with_public_url("javascript:alert(1)") do
      JoobQUI::EmailService.console_url.should be_nil
    end
  end
end
