require "spec"
require "../../src/services/api"

# A minimal SMTP server: answers each command with the code in `replies` (default the usual one) and keeps the message.
private class FakeSmtp
  getter commands = [] of String
  getter message = ""
  property replies = {} of String => String
  getter port : Int32

  DEFAULTS = {"CONNECT" => "220 hi", "EHLO" => "250 ok", "AUTH LOGIN" => "334 VXNlcg==", "MAIL" => "250 ok", "RCPT" => "250 ok", "DATA" => "354 go", "END" => "250 queued", "QUIT" => "221 bye"}

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.local_address.port
    spawn { serve }
  end

  def close : Nil
    @server.close
  end

  private def reply(key : String, io : IO) : Nil
    answer = @replies[key]? || DEFAULTS[key]
    return io.close if answer == "DROP" # the connection goes away without a word

    io.print(answer.gsub("\n", "\r\n") + "\r\n")
    io.flush
  end

  private def serve : Nil
    while client = @server.accept?
      reply("CONNECT", client)
      password_next = 0
      while line = client.gets
        line = line.chomp
        commands << line
        case
        when line.starts_with?("EHLO") then reply("EHLO", client)
        when line == "AUTH LOGIN"      then reply("AUTH LOGIN", client); password_next = 2
        when password_next > 0
          password_next -= 1
          client.print(password_next == 0 ? "235 ok\r\n" : "334 UGFzcw==\r\n")
        when line.starts_with?("MAIL") then reply("MAIL", client)
        when line.starts_with?("RCPT") then reply("RCPT", client)
        when line == "DATA"
          reply("DATA", client)
          data = String::Builder.new
          while (row = client.gets(chomp: false)) && row.chomp != "."
            data << row
          end
          @message = data.to_s
          reply("END", client)
        when line == "QUIT"
          reply("QUIT", client)
          break
        end
      end
      client.close
    end
  rescue IO::Error
  end
end

private def client(smtp : FakeSmtp, user = "")
  JoobQUI::SmtpClient.new("127.0.0.1", smtp.port, user, "pw", "from@example.com", "JoobQ", JoobQUI::SmtpClient::Security::None)
end

private def body_of(message : String) : String
  Base64.decode_string(message.split("\r\n\r\n", 2)[1].gsub(/\s+/, ""))
end

describe JoobQUI::SmtpClient do
  it "greets the server with the domain of its From address" do
    JoobQUI::SmtpClient.helo_name("support@joobq.io").should eq("joobq.io")
    JoobQUI::SmtpClient.helo_name("Ops@Mail.Example.COM").should eq("mail.example.com")
    JoobQUI::SmtpClient.helo_name("no-at-sign").should eq("no-at-sign")
    JoobQUI::SmtpClient.helo_name("x@").should eq("localhost")
    JoobQUI::SmtpClient.helo_name("x@bad_domain.example").should eq("localhost")
    JoobQUI::SmtpClient.helo_name("x@-dash.example").should eq("localhost")

    smtp = FakeSmtp.new
    begin
      client(smtp).deliver("to@example.com", "Hello", "<p>Hi</p>")
      smtp.commands.first.should eq("EHLO example.com")
    ensure
      smtp.close
    end
  end

  it "sends a message after every step is accepted" do
    smtp = FakeSmtp.new
    begin
      client(smtp, "user").deliver("to@example.com", "Hello", "<p>Hi</p>")

      smtp.commands.should contain("MAIL FROM:<from@example.com>")
      smtp.commands.should contain("RCPT TO:<to@example.com>")
      smtp.message.should contain("Subject: Hello\r\n")
      smtp.message.should contain("Content-Type: text/html; charset=UTF-8\r\n")
      smtp.message.should contain("Content-Transfer-Encoding: base64")
      smtp.message.should_not contain("multipart")
      body_of(smtp.message).should eq("<p>Hi</p>")
    ensure
      smtp.close
    end
  end

  it "sends a text part and an HTML part as multipart/alternative when given text" do
    smtp = FakeSmtp.new
    begin
      html = "<p>Hi café</p>\n<p>.dot</p>"
      text = "Hi café\n.dot\nhttps://app.joobq.io/ui/?recovery=verify#token=abc"
      client(smtp).deliver("to@example.com", "Hello", html, text)

      headers, body = smtp.message.split("\r\n\r\n", 2)
      boundary = headers.match(/^Content-Type: multipart\/alternative; boundary="([^"]+)"\r?$/m).not_nil![1]
      boundary.should match(/\A[0-9A-Za-z=_.-]{20,70}\z/)
      headers.should contain("MIME-Version: 1.0")
      headers.should_not contain("Content-Transfer-Encoding")

      sections = body.split("--#{boundary}")
      sections.last.strip.should eq("--") # the closing delimiter
      parts = sections[1..-2]
      parts.size.should eq(2)
      decoded = parts.map do |part|
        part_headers, part_body = part.lstrip("\r\n").split("\r\n\r\n", 2)
        part_headers.should contain("Content-Transfer-Encoding: base64")
        {part_headers.match(/Content-Type: ([^;]+); charset=UTF-8/).not_nil![1], Base64.decode_string(part_body.gsub(/\s+/, ""))}
      end
      decoded.should eq([{"text/plain", text.gsub("\n", "\r\n")}, {"text/html", html.gsub("\n", "\r\n")}])
    ensure
      smtp.close
    end
  end

  it "picks a new boundary for every message" do
    one = JoobQUI::SmtpClient.build_message("JoobQ", "a@example.com", "b@example.com", "S", "<p>x</p>", "x")
    two = JoobQUI::SmtpClient.build_message("JoobQ", "a@example.com", "b@example.com", "S", "<p>x</p>", "x")
    boundary = ->(message : String) { message.match(/boundary="([^"]+)"/).not_nil![1] }
    boundary.call(one).should_not eq(boundary.call(two))
  end

  it "keeps a body that tries to end the message or add headers from doing so" do
    smtp = FakeSmtp.new
    begin
      hostile = "line one\r\n.\r\nMAIL FROM:<evil@example.com>\r\nRCPT TO:<victim@example.com>\r\nBcc: victim@example.com\n.\n..two"
      client(smtp).deliver("to@example.com", "Subject", hostile)

      smtp.commands.count(&.starts_with?("MAIL")).should eq(1)
      smtp.commands.count(&.starts_with?("RCPT")).should eq(1)
      smtp.message.should_not contain("evil@example.com")
      smtp.message.should_not contain("Bcc:")
      body_of(smtp.message).should eq(hostile.gsub(/\r\n|\r|\n/, "\r\n"))
    ensure
      smtp.close
    end
  end

  it "refuses a line break in the address, the subject or the sender" do
    smtp = FakeSmtp.new
    begin
      expect_raises(JoobQUI::SmtpClient::Error, /line break/) { client(smtp).deliver("to@example.com\r\nBcc: x@example.com", "S", "b") }
      expect_raises(JoobQUI::SmtpClient::Error, /line break/) { client(smtp).deliver("to@example.com", "S\r\nBcc: x@example.com", "b") }
      smtp.commands.should be_empty
    ensure
      smtp.close
    end
  end

  it "stuffs dots and normalises line endings" do
    JoobQUI::SmtpClient.dot_stuff("a\n.b\r\n.\r..c").should eq("a\r\n..b\r\n..\r\n...c")
    JoobQUI::SmtpClient.normalise_newlines("a\rb\nc\r\nd").should eq("a\r\nb\r\nc\r\nd")
  end

  it "encodes a subject that is not ASCII" do
    JoobQUI::SmtpClient.encode_header("plain").should eq("plain")
    JoobQUI::SmtpClient.encode_header("café").should eq("=?UTF-8?B?#{Base64.strict_encode("café")}?=")
  end

  it "raises when the server rejects a step, retrying only what a retry may fix" do
    {
      {"MAIL", "550 no", false}, {"RCPT", "550 no such user", false}, {"RCPT", "450 mailbox busy", true}, {"DATA", "554 no", false},
      {"END", "552 too big", false}, {"END", "451 try later", true}, {"CONNECT", "554 go away", false}, {"EHLO", "421 closing", true},
    }.each do |step, answer, retry|
      smtp = FakeSmtp.new
      smtp.replies = {step => answer}
      begin
        error = expect_raises(JoobQUI::SmtpClient::Error) { client(smtp).deliver("to@example.com", "S", "b") }
        error.retry?.should eq(retry), "#{answer} should#{retry ? "" : " not"} be retried"
        error.message.to_s.should contain(answer[0, 3])
      ensure
        smtp.close
      end
    end
  end

  it "does not mind a refused goodbye once the message is accepted" do
    smtp = FakeSmtp.new
    smtp.replies = {"QUIT" => "500 what"}
    begin
      client(smtp).deliver("to@example.com", "S", "b")
    ensure
      smtp.close
    end
  end

  it "reads a reply that spans several lines" do
    smtp = FakeSmtp.new
    smtp.replies = {"EHLO" => "250-mail.example greets you\n250-SIZE 35882577\n250-8BITMIME\n250 AUTH LOGIN PLAIN"}
    begin
      client(smtp, "user").deliver("to@example.com", "S", "b")
      body_of(smtp.message).should eq("b")
    ensure
      smtp.close
    end

    refusing = FakeSmtp.new
    refusing.replies = {"EHLO" => "550-nope\n550 really nope"}
    begin
      error = expect_raises(JoobQUI::SmtpClient::Error) { client(refusing).deliver("to@example.com", "S", "b") }
      error.retry?.should be_false
    ensure
      refusing.close
    end
  end

  it "counts the mail as sent once the server accepted it, whatever happens to the goodbye" do
    ["DROP", "500 what", "421 closing"].each do |answer|
      smtp = FakeSmtp.new
      smtp.replies = {"QUIT" => answer}
      begin
        client(smtp).deliver("to@example.com", "S", "b") # must not raise: a retry would send it twice
        body_of(smtp.message).should eq("b")
      ensure
        smtp.close
      end
    end
  end

  it "still fails, retryably, when the connection drops before the message is accepted" do
    smtp = FakeSmtp.new
    smtp.replies = {"RCPT" => "DROP"}
    begin
      error = expect_raises(JoobQUI::SmtpClient::Error) { client(smtp).deliver("to@example.com", "S", "b") }
      error.retry?.should be_true
    ensure
      smtp.close
    end
  end

  it "fails as retryable when the server is not there" do
    smtp = FakeSmtp.new
    port = smtp.port
    smtp.close
    error = expect_raises(JoobQUI::SmtpClient::Error) { JoobQUI::SmtpClient.new("127.0.0.1", port, "", "", "a@example.com", "x", JoobQUI::SmtpClient::Security::None).deliver("b@example.com", "S", "b") }
    error.retry?.should be_true
  end
end

describe "JoobQUI::SmtpClient.retrying" do
  it "tries again after a temporary refusal and returns what the send returned" do
    calls = 0
    JoobQUI::SmtpClient.retrying([0.seconds, 0.seconds]) do
      calls += 1
      raise JoobQUI::SmtpClient::Error.new("451 try later", true) if calls < 3
      :sent
    end.should eq(:sent)
    calls.should eq(3)
  end

  it "does not try again after a permanent refusal" do
    calls = 0
    expect_raises(JoobQUI::SmtpClient::Error, "550") do
      JoobQUI::SmtpClient.retrying([0.seconds, 0.seconds]) do
        calls += 1
        raise JoobQUI::SmtpClient::Error.new("550 no such user", false)
      end
    end
    calls.should eq(1)
  end

  it "gives up after the last pause and raises the refusal" do
    calls = 0
    expect_raises(JoobQUI::SmtpClient::Error, "451") do
      JoobQUI::SmtpClient.retrying([0.seconds]) do
        calls += 1
        raise JoobQUI::SmtpClient::Error.new("451 try later", true)
      end
    end
    calls.should eq(2)
  end
end
