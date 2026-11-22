module JoobQUI
  # Sends one message over SMTP, checking what the server answers at every step. A refusal raises `SmtpClient::Error`:
  # a 4xx answer (or a network failure) is `retry?`, a 5xx answer is not.
  class SmtpClient
    CONNECT_TIMEOUT = 10.seconds
    IO_TIMEOUT      = 15.seconds
    DEADLINE        = 30.seconds # the whole conversation

    class Error < Exception
      getter? retry : Bool

      def initialize(message : String, @retry : Bool)
        super(message)
      end
    end

    # How long to wait before the second and the third try of `retrying`. Specs set it to nothing.
    class_property retry_pauses : Array(Time::Span) = [2.seconds, 15.seconds]

    # Runs a send and tries it again, after a pause, when the server's refusal is temporary (a 4xx answer or a network
    # failure: `Error#retry?`). A send never fails once the server has accepted the message (see `run`), so a second
    # try cannot deliver twice. A permanent refusal, and the last temporary one, are raised.
    def self.retrying(pauses : Array(Time::Span) = retry_pauses, &)
      attempt = 0
      loop do
        begin
          return yield
        rescue ex : Error
          raise ex unless ex.retry? && attempt < pauses.size
          sleep pauses[attempt]
          attempt += 1
        end
      end
    end

    enum Security
      StartTls # the usual submission port: plain greeting, then upgrade
      None     # for tests and local relays
    end

    def initialize(@host : String, @port : Int32, @username : String, @password : String, @from : String, @from_name : String,
                   @security : Security = Security::StartTls)
    end

    # The name this client greets the server with (EHLO): the domain of its own From address, so each deployment
    # introduces itself as the domain it sends for; `localhost` when that is not a plain hostname.
    def self.helo_name(from : String) : String
      domain = from.rpartition('@').last.strip.downcase
      valid = !domain.empty? && domain.size <= 253 && domain.split('.').all? { |label| /\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/.matches?(label) }
      valid ? domain : "localhost"
    end

    private def helo_name : String
      self.class.helo_name(@from)
    end

    # With `text_body` the message is `multipart/alternative` (a plain-text part, then the HTML part); without it,
    # a single HTML body as before.
    def deliver(to : String, subject : String, html_body : String, text_body : String? = nil) : Nil
      [to, subject, @from, @from_name].each { |value| raise Error.new("A header value contains a line break", false) if value.includes?('\r') || value.includes?('\n') }

      socket = begin
        TCPSocket.new(@host, @port, connect_timeout: CONNECT_TIMEOUT)
      rescue ex : Socket::Error | IO::Error
        raise Error.new("SMTP server could not be reached (#{ex.class.name.split("::").last})", true)
      end
      socket.read_timeout = IO_TIMEOUT
      socket.write_timeout = IO_TIMEOUT
      accepted = Atomic(Int32).new(0)
      outcome = ::Channel(Exception?).new(1)
      spawn do
        outcome.send(run(socket, to, subject, html_body, text_body, accepted))
      end
      select
      when failure = outcome.receive
        raise failure if failure
      when timeout(DEADLINE)
        socket.close rescue nil
        # Time ran out after the server took the message (only its goodbye was slow): the mail is sent.
        raise Error.new("SMTP server did not finish in time", true) if accepted.get.zero?
      end
    end

    # Runs the conversation and hands back what went wrong, if anything. Once the server has accepted the message nothing
    # that happens afterwards (a failing QUIT, a dropped connection) can make the send a failure, or a retry would send it twice.
    private def run(socket : TCPSocket, to : String, subject : String, html_body : String, text_body : String?, accepted : Atomic(Int32)) : Exception?
      converse(socket, to, subject, html_body, text_body, accepted)
      nil
    rescue ex : Error
      ex
    rescue ex : IO::Error | OpenSSL::SSL::Error
      return nil if accepted.get > 0

      text = ex.message.to_s.downcase
      untrusted = ex.is_a?(OpenSSL::SSL::Error) && (text.includes?("verif") || text.includes?("certificate") || text.includes?("hostname"))
      Error.new(untrusted ? "SMTP server's certificate was not accepted" : "SMTP connection failed (#{ex.class.name.split("::").last})", !untrusted)
    rescue ex
      accepted.get > 0 ? nil : ex
    ensure
      socket.close rescue nil
    end

    private def converse(socket : TCPSocket, to : String, subject : String, html_body : String, text_body : String?, accepted : Atomic(Int32)) : Nil
      io : IO = socket
      expect(read_reply(io), 220)
      command(io, "EHLO #{helo_name}", 250)
      if @security.start_tls?
        command(io, "STARTTLS", 220)
        io = OpenSSL::SSL::Socket::Client.new(socket, context: OpenSSL::SSL::Context::Client.new, sync_close: false, hostname: @host)
        command(io, "EHLO #{helo_name}", 250)
      end
      unless @username.empty?
        command(io, "AUTH LOGIN", 334)
        command(io, Base64.strict_encode(@username), 334)
        command(io, Base64.strict_encode(@password), 235)
      end
      command(io, "MAIL FROM:<#{@from}>", 250)
      command(io, "RCPT TO:<#{to}>", 250, 251)
      command(io, "DATA", 354)
      io.print(SmtpClient.dot_stuff(SmtpClient.build_message(@from_name, @from, to, subject, html_body, text_body)))
      io.print("\r\n.\r\n")
      io.flush
      expect(read_reply(io), 250)
      accepted.set(1) # the message is delivered; from here on nothing can undo that
      begin
        command(io, "QUIT", 221)
      rescue
        # a rude or missing goodbye does not matter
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

    # Headers, then the body as base64 (so no byte of it can be taken for protocol). With `text_body`, the body is
    # `multipart/alternative`: the text part first and the HTML part last, the one clients prefer.
    def self.build_message(from_name : String, from : String, to : String, subject : String, html_body : String, text_body : String? = nil) : String
      String.build do |msg|
        msg << "From: " << encode_header(from_name) << " <" << from << ">\r\n"
        msg << "To: " << to << "\r\n"
        msg << "Subject: " << encode_header(subject) << "\r\n"
        msg << "Date: " << Time.utc.to_rfc2822 << "\r\n"
        msg << "MIME-Version: 1.0\r\n"
        if text_body
          # Base64 never writes `-` or `_`, so no encoded line can be taken for this boundary.
          boundary = "=_joobq_#{Random::Secure.hex(16)}"
          msg << "Content-Type: multipart/alternative; boundary=\"" << boundary << "\"\r\n"
          msg << "\r\n"
          part(msg, boundary, "text/plain", text_body)
          part(msg, boundary, "text/html", html_body)
          msg << "--" << boundary << "--"
        else
          body(msg, "text/html", html_body)
        end
      end
    end

    private def self.part(msg : String::Builder, boundary : String, type : String, content : String) : Nil
      msg << "--" << boundary << "\r\n"
      body(msg, type, content)
      msg << "\r\n"
    end

    private def self.body(msg : String::Builder, type : String, content : String) : Nil
      msg << "Content-Type: " << type << "; charset=UTF-8\r\n"
      msg << "Content-Transfer-Encoding: base64\r\n"
      msg << "\r\n"
      msg << Base64.encode(normalise_newlines(content)).gsub("\n", "\r\n").rstrip
    end
  end
end
