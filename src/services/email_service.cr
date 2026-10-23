require "html"
require "socket"
require "base64"
require "openssl"

module JoobQUI
  class EmailService < BaseService
    class_getter smtp_host : String { ENV.fetch("SMTP_HOST", "smtp.example.com") }
    class_getter smtp_port : Int32 { ENV.fetch("SMTP_PORT", "587").to_i }
    class_getter smtp_username : String { ENV.fetch("SMTP_USERNAME", "") }
    class_getter smtp_password : String { ENV.fetch("SMTP_PASSWORD", "") }
    class_getter from_email : String { ENV.fetch("SMTP_FROM", "noreply@joobq.dev") }
    class_getter from_name : String { ENV.fetch("SMTP_FROM_NAME", "JoobQ") }

    def configured? : Bool
      !EmailService.smtp_host.empty? &&
        EmailService.smtp_host != "smtp.example.com" &&
        !EmailService.smtp_username.empty? &&
        EmailService.smtp_username != "..."
    end

    def send_welcome_email(email : String, username : String) : Hash(String, String | Bool)
      execute_operation("send_welcome_email") do
        unless configured?
          Log.warn { "SMTP not configured, skipping welcome email to #{email}" }
          return success_response("Email skipped (SMTP not configured)")
        end

        subject = "Welcome to JoobQ - Get Started"
        body = build_welcome_body(username)
        send_email(to: email, subject: subject, html_body: body)

        Log.info { "Welcome email sent to #{email}" }
        success_response("Welcome email sent to #{email}")
      end
    end

    # Sends one HTML message. The recovery mails go through here, so how a message is carried stays this class's business.
    def deliver(to : String, subject : String, html_body : String) : Nil
      send_email(to: to, subject: subject, html_body: html_body)
    end

    # Mails the link that lets someone choose a new password. Raises when the mail cannot be sent: the caller decides
    # what that means (the person asking is never told).
    def deliver_password_reset(email : String, username : String, link : String) : Nil
      deliver(to: email, subject: "Reset your JoobQ password", html_body: build_link_body(username,
        "Someone asked to reset the password of your JoobQ account. If that was you, choose a new password here. The link works once and expires in 30 minutes.",
        "Choose a new password", link,
        "If you did not ask for this, ignore this message: your password has not changed."))
    end

    # Mails the link that confirms the address of a new account.
    def deliver_email_verification(email : String, username : String, link : String) : Nil
      deliver(to: email, subject: "Confirm your JoobQ email address", html_body: build_link_body(username,
        "Confirm this address to activate your JoobQ account. The link works once and expires in 24 hours.",
        "Confirm email address", link,
        "If you did not create an account, ignore this message."))
    end

    def send_beta_invite_email(email : String, username : String) : Hash(String, String | Bool)
      execute_operation("send_beta_invite_email") do
        unless configured?
          Log.warn { "SMTP not configured, skipping beta invite email to #{email}" }
          return success_response("Email skipped (SMTP not configured)")
        end

        subject = "You're Invited to the JoobQ Beta Program"
        body = build_beta_invite_body(username)
        send_email(to: email, subject: subject, html_body: body)

        Log.info { "Beta invite email sent to #{email}" }
        success_response("Beta invite email sent to #{email}")
      end
    end

    def send_subscription_confirmation_email(email : String, username : String, plan : String) : Hash(String, String | Bool)
      execute_operation("send_subscription_confirmation_email") do
        unless configured?
          Log.warn { "SMTP not configured, skipping subscription email to #{email}" }
          return success_response("Email skipped (SMTP not configured)")
        end

        subject = "JoobQ #{plan.capitalize} Plan - Subscription Confirmed"
        body = build_subscription_body(username, plan)
        send_email(to: email, subject: subject, html_body: body)

        Log.info { "Subscription confirmation email sent to #{email}" }
        success_response("Subscription confirmation email sent to #{email}")
      end
    end

    protected def send_email(to : String, subject : String, html_body : String)
      socket = TCPSocket.new(EmailService.smtp_host, EmailService.smtp_port)

      begin
        # Read greeting
        read_response(socket)

        # EHLO
        send_command(socket, "EHLO joobq.dev")

        # STARTTLS
        send_command(socket, "STARTTLS")

        # Upgrade to TLS
        tls_context = OpenSSL::SSL::Context::Client.new
        tls_socket = OpenSSL::SSL::Socket::Client.new(socket, context: tls_context, hostname: EmailService.smtp_host)

        # Re-EHLO after TLS
        send_command(tls_socket, "EHLO joobq.dev")

        # AUTH LOGIN
        send_command(tls_socket, "AUTH LOGIN")
        send_command(tls_socket, Base64.strict_encode(EmailService.smtp_username))
        send_command(tls_socket, Base64.strict_encode(EmailService.smtp_password))

        # MAIL FROM
        send_command(tls_socket, "MAIL FROM:<#{EmailService.from_email}>")

        # RCPT TO
        send_command(tls_socket, "RCPT TO:<#{to}>")

        # DATA
        send_command(tls_socket, "DATA")

        # Send message
        message = build_mime_message(to, subject, html_body)
        tls_socket.print(message)
        tls_socket.print("\r\n.\r\n")
        read_response(tls_socket)

        # QUIT
        send_command(tls_socket, "QUIT")

        tls_socket.close
      ensure
        socket.close
      end
    end

    private def send_command(io : IO, command : String) : String
      io.print("#{command}\r\n")
      io.flush
      read_response(io)
    end

    private def read_response(io : IO) : String
      response = ""
      loop do
        line = io.gets || ""
        response += line + "\n"
        break unless line.size > 3 && line[3] == '-'
      end
      response
    end

    private def build_mime_message(to : String, subject : String, html_body : String) : String
      boundary = "----=_JoobQ_#{Random.new.hex(16)}"

      String.build do |msg|
        msg << "From: #{EmailService.from_name} <#{EmailService.from_email}>\r\n"
        msg << "To: #{to}\r\n"
        msg << "Subject: #{subject}\r\n"
        msg << "MIME-Version: 1.0\r\n"
        msg << "Content-Type: multipart/alternative; boundary=\"#{boundary}\"\r\n"
        msg << "\r\n"
        msg << "--#{boundary}\r\n"
        msg << "Content-Type: text/html; charset=UTF-8\r\n"
        msg << "Content-Transfer-Encoding: 8bit\r\n"
        msg << "\r\n"
        msg << html_body
        msg << "\r\n"
        msg << "--#{boundary}--"
      end
    end

    private def build_link_body(username : String, text : String, action : String, link : String, footer : String) : String
      <<-HTML
      <!DOCTYPE html>
      <html>
      <head><meta charset="utf-8"></head>
      <body style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px; color: #333;">
        <p>Hi #{HTML.escape(username)},</p>
        <p>#{text}</p>
        <p style="text-align: center; padding: 20px 0;"><a href="#{HTML.escape(link)}" style="display: inline-block; background: #696cff; color: white; padding: 12px 30px; border-radius: 6px; text-decoration: none; font-weight: bold;">#{action}</a></p>
        <p style="font-size: 12px; color: #999;">#{footer}</p>
      </body>
      </html>
      HTML
    end

    private def build_welcome_body(username : String) : String
      <<-HTML
      <!DOCTYPE html>
      <html>
      <head><meta charset="utf-8"></head>
      <body style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px; color: #333;">
        <div style="text-align: center; padding: 30px 0; border-bottom: 2px solid #696cff;">
          <h1 style="color: #696cff; margin: 0;">Welcome to JoobQ</h1>
        </div>

        <div style="padding: 30px 0;">
          <p>Hi #{username},</p>
          <p>Welcome to JoobQ! Your account has been created and you're ready to start monitoring your background job queues.</p>

          <h3 style="color: #696cff;">Getting Started</h3>
          <ol style="line-height: 1.8;">
            <li><strong>Connect your Redis instance</strong> - Configure your JoobQ workers to point to your Redis server</li>
            <li><strong>View your Dashboard</strong> - Monitor queue health, job throughput, and error rates in real-time</li>
            <li><strong>Explore Queue Analytics</strong> - Drill into per-queue percentile latency (p50, p95, p99)</li>
            <li><strong>Set Up Alerts</strong> - Configure threshold alerts for error rates, queue depth, and latency</li>
          </ol>

          <h3 style="color: #696cff;">Helpful Links</h3>
          <ul style="line-height: 1.8;">
            <li><a href="https://joobq.dev/dashboard" style="color: #696cff;">Dashboard</a></li>
            <li><a href="https://joobq.dev/onboarding" style="color: #696cff;">Onboarding Checklist</a></li>
            <li><a href="https://joobq.dev/pricing" style="color: #696cff;">View Plans</a></li>
          </ul>

          <p>If you have any questions or feedback, don't hesitate to reach out through the <a href="https://joobq.dev/feedback" style="color: #696cff;">feedback form</a>.</p>

          <p>Happy monitoring!<br>The JoobQ Team</p>
        </div>

        <div style="border-top: 1px solid #e0e0e0; padding-top: 20px; font-size: 12px; color: #999; text-align: center;">
          <p>&copy; #{Time.utc.year} JoobQ. All rights reserved.</p>
          <p><a href="https://joobq.dev/terms" style="color: #999;">Terms</a> &middot; <a href="https://joobq.dev/privacy" style="color: #999;">Privacy</a></p>
        </div>
      </body>
      </html>
      HTML
    end

    private def build_beta_invite_body(username : String) : String
      <<-HTML
      <!DOCTYPE html>
      <html>
      <head><meta charset="utf-8"></head>
      <body style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px; color: #333;">
        <div style="text-align: center; padding: 30px 0; border-bottom: 2px solid #696cff;">
          <h1 style="color: #696cff; margin: 0;">You're In! JoobQ Beta</h1>
        </div>

        <div style="padding: 30px 0;">
          <p>Hi #{username},</p>
          <p>You've been invited to the <strong>JoobQ Beta Program</strong>. You now have full access to all Pro features for 30 days at no cost.</p>

          <h3 style="color: #696cff;">What's Included</h3>
          <ul style="line-height: 1.8;">
            <li>Advanced percentile analytics (p50, p95, p99)</li>
            <li>Real-time alerting with configurable thresholds</li>
            <li>Per-queue health monitoring and drill-down</li>
            <li>Job batching, rate limiting, and unique jobs</li>
            <li>CSV/JSON data export</li>
          </ul>

          <h3 style="color: #696cff;">We Want Your Feedback</h3>
          <p>As a beta user, your feedback is invaluable. Please share your experience, report any issues, or suggest features through our <a href="https://joobq.dev/feedback" style="color: #696cff;">feedback form</a>.</p>

          <div style="text-align: center; padding: 20px 0;">
            <a href="https://joobq.dev/dashboard" style="display: inline-block; background: #696cff; color: white; padding: 12px 30px; border-radius: 6px; text-decoration: none; font-weight: bold;">Open Dashboard</a>
          </div>

          <p>Thank you for being an early adopter!<br>The JoobQ Team</p>
        </div>

        <div style="border-top: 1px solid #e0e0e0; padding-top: 20px; font-size: 12px; color: #999; text-align: center;">
          <p>&copy; #{Time.utc.year} JoobQ. All rights reserved.</p>
          <p><a href="https://joobq.dev/terms" style="color: #999;">Terms</a> &middot; <a href="https://joobq.dev/privacy" style="color: #999;">Privacy</a></p>
        </div>
      </body>
      </html>
      HTML
    end

    private def build_subscription_body(username : String, plan : String) : String
      <<-HTML
      <!DOCTYPE html>
      <html>
      <head><meta charset="utf-8"></head>
      <body style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 600px; margin: 0 auto; padding: 20px; color: #333;">
        <div style="text-align: center; padding: 30px 0; border-bottom: 2px solid #696cff;">
          <h1 style="color: #696cff; margin: 0;">Subscription Confirmed</h1>
        </div>

        <div style="padding: 30px 0;">
          <p>Hi #{username},</p>
          <p>Your <strong>JoobQ #{plan.capitalize}</strong> subscription is now active. You have full access to all #{plan.capitalize} plan features.</p>

          <h3 style="color: #696cff;">Your Plan</h3>
          <div style="background: #f8f9fa; border-radius: 8px; padding: 20px; margin: 15px 0;">
            <p style="margin: 0; font-size: 18px; font-weight: bold; color: #696cff;">JoobQ #{plan.capitalize}</p>
            <p style="margin: 5px 0 0;">All Pro features included</p>
          </div>

          <h3 style="color: #696cff;">Manage Your Subscription</h3>
          <p>You can manage your subscription, update payment methods, or view invoices through the <a href="https://joobq.dev/pricing/portal" style="color: #696cff;">billing portal</a>.</p>

          <p>Thank you for choosing JoobQ!<br>The JoobQ Team</p>
        </div>

        <div style="border-top: 1px solid #e0e0e0; padding-top: 20px; font-size: 12px; color: #999; text-align: center;">
          <p>&copy; #{Time.utc.year} JoobQ. All rights reserved.</p>
          <p><a href="https://joobq.dev/terms" style="color: #999;">Terms</a> &middot; <a href="https://joobq.dev/privacy" style="color: #999;">Privacy</a></p>
        </div>
      </body>
      </html>
      HTML
    end
  end
end
