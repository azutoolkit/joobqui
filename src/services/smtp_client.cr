require "base64"
require "openssl"
require "socket"

module JoobQUI
  # Sends one message over SMTP, checking what the server answers at every step. A refusal raises `SmtpClient::Error`:
  # a 4xx answer (or a network failure) is `retry?`, a 5xx answer is not.
  class SmtpClient
    CONNECT_TIMEOUT = 10.seconds
    IO_TIMEOUT      = 15.seconds

    class Error < Exception
      getter? retry : Bool

      def initialize(message : String, @retry : Bool)
        super(message)
      end
    end

    enum Security
      StartTls # the usual submission port: plain greeting, then upgrade
      None     # for tests and local relays
    end

    def initialize(@host : String, @port : Int32, @username : String, @password : String, @from : String, @from_name : String,
                   @security : Security = Security::StartTls)
    end

    def deliver(to : String, subject : String, html_body : String) : Nil
      [to, subject, @from, @from_name].each { |value| raise Error.new("A header value contains a line break", false) if value.includes?('\r') || value.includes?('\n') }

      socket = TCPSocket.new(@host, @port, connect_timeout: CONNECT_TIMEOUT)
      begin
        socket.read_timeout = IO_TIMEOUT
        socket.write_timeout = IO_TIMEOUT
        converse(socket, to, subject, html_body)
      rescue ex : Error
        raise ex
      rescue ex : IO::Error | OpenSSL::SSL::Error
        raise Error.new("SMTP connection failed (#{ex.class.name.split("::").last})", true)
      ensure
        socket.close rescue nil
      end
    rescue ex : Socket::Error | IO::Error
      raise Error.new("SMTP server could not be reached (#{ex.class.name.split("::").last})", true)
    end

    private def converse(socket : TCPSocket, to : String, subject : String, html_body : String) : Nil
      io : IO = socket
      expect(read_reply(io), 220)
      command(io, "EHLO joobq.dev", 250)
      if @security.start_tls?
        command(io, "STARTTLS", 220)
        io = OpenSSL::SSL::Socket::Client.new(socket, context: OpenSSL::SSL::Context::Client.new, sync_close: false, hostname: @host)
        command(io, "EHLO joobq.dev", 250)
      end
      unless @username.empty?
        command(io, "AUTH LOGIN", 334)
        command(io, Base64.strict_encode(@username), 334)
        command(io, Base64.strict_encode(@password), 235)
      end
      command(io, "MAIL FROM:<#{@from}>", 250)
      command(io, "RCPT TO:<#{to}>", 250, 251)
      command(io, "DATA", 354)
      io.print(SmtpClient.dot_stuff(SmtpClient.build_message(@from_name, @from, to, subject, html_body)))
      io.print("\r\n.\r\n")
      io.flush
      expect(read_reply(io), 250)
      begin
        command(io, "QUIT", 221)
      rescue Error
        # the message was accepted; a rude goodbye does not undo that
      end
    end

    private def command(io : IO, line : String, *accepted : Int32) : String
      io.print("#{line}\r\n")
      io.flush
      expect(read_reply(io), *accepted)
    end

    # The whole reply (continuation lines `250-...` included) as {code, text}.
    private def read_reply(io : IO) : {Int32, String}
      text = String::Builder.new
      loop do
        line = io.gets || raise Error.new("SMTP server closed the connection", true)
        text << line.rstrip << '\n'
        code = line[0, 3].to_i? || raise Error.new("SMTP server sent a reply that is not understood", false)
        return {code, text.to_s} unless line.size > 3 && line[3] == '-'
      end
    end

    private def expect(reply : {Int32, String}, *accepted : Int32) : String
      code, text = reply
      return text if accepted.includes?(code)

      raise Error.new("SMTP server answered #{code} where #{accepted.join(" or ")} was expected", (400..499).includes?(code))
    end

    # Plain `\n`, `\r` and `\r\n` all become `\r\n`, so the body cannot end the message early or start a header.
    def self.normalise_newlines(text : String) : String
      text.gsub(/\r\n|\r|\n/, "\r\n")
    end

    # A line that starts with "." would be read as part of the end-of-data marker or have its dot eaten.
    def self.dot_stuff(message : String) : String
      normalise_newlines(message).gsub(/^\./m, "..")
    end

    def self.encode_header(value : String) : String
      value.ascii_only? ? value : "=?UTF-8?B?#{Base64.strict_encode(value)}?="
    end

    # Headers, then the body as base64 (so no byte of it can be taken for protocol).
    def self.build_message(from_name : String, from : String, to : String, subject : String, html_body : String) : String
      String.build do |msg|
        msg << "From: " << encode_header(from_name) << " <" << from << ">\r\n"
        msg << "To: " << to << "\r\n"
        msg << "Subject: " << encode_header(subject) << "\r\n"
        msg << "Date: " << Time.utc.to_rfc2822 << "\r\n"
        msg << "MIME-Version: 1.0\r\n"
        msg << "Content-Type: text/html; charset=UTF-8\r\n"
        msg << "Content-Transfer-Encoding: base64\r\n"
        msg << "\r\n"
        msg << Base64.encode(normalise_newlines(html_body)).gsub("\n", "\r\n").rstrip
      end
    end
  end
end
