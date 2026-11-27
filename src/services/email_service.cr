require "../utils/mail_palette"

module JoobQUI
  class EmailService < BaseService
    # The mails' colours and typeface: the one set the portal's mails use too.
    private alias P = MailPalette
    # A link in the body, and the one button a mail has: the accent, white text on it.
    LINK   = "color: #{P::ACCENT};"
    BUTTON = "display: inline-block; background: #{P::ACCENT}; color: #ffffff; padding: 12px 24px; border-radius: 6px; text-decoration: none; font-weight: 600;"
    BODY   = "font-family: #{P::FONT}; max-width: 600px; margin: 0 auto; padding: 20px; color: #{P::INK}; line-height: 1.6;"
    H3     = "margin: 24px 0 8px; font-size: 16px; font-weight: 600; color: #{P::INK};"

    # Where the links in a message point: the public website, the licence portal (billing), the address for
    # questions, and this server's own console (only when its public address is known).
    WEBSITE = "https://www.joobq.io"
    PORTAL  = "https://app.joobq.io/ui/"
    CONTACT = "mailto:sales@joobq.io"

    # This server's console, from its public address (`AccountRecovery.public_url`), when that is an http(s) URL.
    def self.console_url : String?
      origin = AccountRecovery.public_url
      return nil unless origin
      uri = URI.parse(origin)
      return nil unless uri.scheme.in?("https", "http") && uri.host.presence
      "#{origin}/ui/"
    rescue URI::Error
      nil
    end

    # Read for every message (`Settings::Live`: a change saved in the console applies without a restart).
    def self.smtp_host : String
      setting("SMTP_HOST") || "smtp.example.com"
    end

    def self.smtp_port : Int32
      setting("SMTP_PORT").try(&.to_i?) || 587
    end

    def self.smtp_username : String
      setting("SMTP_USERNAME") || ""
    end

    def self.smtp_password : String
      setting("SMTP_PASSWORD") || ""
    end

    def self.from_email : String
      setting("SMTP_FROM") || EmailService.default_from(smtp_username, smtp_host)
    end

    # The sender when `SMTP_FROM` is not set: the SMTP user when that is an address (most providers accept only it),
    # else `noreply@` the mail server's host. This server's own, never the vendor's domain.
    def self.default_from(username : String?, host : String?) : String
      user = username.to_s.strip
      return user if user.includes?('@') && !user.each_char.any? { |char| char.whitespace? || char.control? }
      "noreply@#{host.to_s.strip.presence || "localhost"}"
    end

    def self.from_name : String
      setting("SMTP_FROM_NAME") || "JoobQ"
    end

    private def self.setting(name : String) : String?
      Settings::Live.value(name).try(&.strip.presence)
    end

    # Whether mail can be sent: a real host (not the placeholder) and a user name (an anonymous relay is not supported).
    # One definition for the sender and for the start-up check.
    def self.ready?(host : String?, username : String?) : Bool
      host = host.to_s.strip
      username = username.to_s.strip
      !host.empty? && host != "smtp.example.com" && !username.empty? && username != "..."
    end

    def configured? : Bool
      EmailService.ready?(EmailService.smtp_host, EmailService.smtp_username)
    end

    def send_welcome_email(email : String, username : String) : Hash(String, String | Bool)
      deliver_campaign("send_welcome_email", email, "welcome", "Welcome to JoobQ - Get Started", "Welcome email") do
        build_welcome_body(username)
      end
    end

    # Mails the link that lets someone choose a new password. Raises when the mail cannot be sent: the person asking is never told.
    def deliver_password_reset(email : String, username : String, link : String) : Nil
      deliver(to: email, subject: "Reset your JoobQ password", html_body: build_link_body(username,
        "Someone asked to reset the password of your JoobQ account. If that was you, choose a new password here. The link works once and expires in 30 minutes.",
        "Choose a new password", link,
        "If you did not ask for this, ignore this message: your password has not changed."))
    end

    # Mails the link that confirms the address of a new account.
    def deliver_email_verification(email : String, username : String, link : String) : Nil
      deliver(to: email, subject: "Confirm your JoobQ email address", html_body: build_link_body(username,
        "Confirm this address to activate your JoobQ account. The link works once and expires in 24 hours; you will be asked for the password you chose when you signed up.",
        "Confirm email address", link,
        "If you did not create an account, ignore this message."))
    end

    def send_beta_invite_email(email : String, username : String) : Hash(String, String | Bool)
      deliver_campaign("send_beta_invite_email", email, "beta invite", "You're Invited to the JoobQ Beta Program", "Beta invite email") do
        build_beta_invite_body(username)
      end
    end

    def send_subscription_confirmation_email(email : String, username : String, plan : String) : Hash(String, String | Bool)
      deliver_campaign("send_subscription_confirmation_email", email, "subscription", "JoobQ #{HTML.escape(plan.capitalize)} Plan - Subscription Confirmed", "Subscription confirmation email") do
        build_subscription_body(username, plan)
      end
    end

    # Sends one message for the alert and recovery channels. Unlike the `send_*_email` methods it raises when it cannot (an
    # `SmtpClient::Error`, whose `retry?` says if trying again may help), so the caller can retry and report the failure.
    def deliver(to : String, subject : String, html_body : String) : Nil
      raise SmtpClient::Error.new("SMTP is not configured (set SMTP_HOST and SMTP_USERNAME)", false) unless configured?

      send_email(to: to, subject: subject, html_body: html_body)
    end

    private def deliver_campaign(operation : String, email : String, kind : String, subject : String, summary : String, & : -> String) : Hash(String, String | Bool)
      execute_operation(operation) do
        unless configured?
          Log.warn { "SMTP not configured, skipping #{kind} email" }
          return success_response("Email skipped (SMTP not configured)")
        end

        send_email(to: email, subject: subject, html_body: yield)
        Log.info { "#{summary} sent" }
        success_response("#{summary} sent to #{email}")
      end
    end

    private def send_email(to : String, subject : String, html_body : String)
      client.deliver(to, subject, html_body)
    end

    private def client : SmtpClient
      SmtpClient.new(EmailService.smtp_host, EmailService.smtp_port, EmailService.smtp_username, EmailService.smtp_password,
        EmailService.from_email, EmailService.from_name)
    end

    private def build_link_body(username : String, text : String, action : String, link : String, footer : String) : String
      <<-HTML
      <!DOCTYPE html>
      <html>
      <head><meta charset="utf-8"></head>
      <body style="#{BODY}">
        <p>Hi #{HTML.escape(username)},</p>
        <p style="color: #{P::MUTED};">#{text}</p>
        <p style="padding: 12px 0;"><a href="#{HTML.escape(link)}" style="#{BUTTON}">#{action}</a></p>
        <p style="font-size: 12px; color: #{P::FAINT};">#{footer}</p>
      </body>
      </html>
      HTML
    end

    private def render_layout(heading : String, username : String, & : -> String) : String
      <<-HTML
      <!DOCTYPE html>
      <html>
      <head><meta charset="utf-8"></head>
      <body style="#{BODY}">
        <div style="padding: 24px 0; border-bottom: 1px solid #{P::LINE};">
          <h1 style="margin: 0; font-size: 24px; font-weight: 600; letter-spacing: -0.02em; color: #{P::INK};">#{heading}</h1>
        </div>

        <div style="padding: 30px 0;">
          <p>Hi #{HTML.escape(username)},</p>
      #{yield}
        </div>

        <div style="border-top: 1px solid #{P::LINE}; padding-top: 20px; font-size: 12px; color: #{P::FAINT};">
          <p>&copy; #{Time.utc.year} JoobQ. All rights reserved.</p>
          <p><a href="#{WEBSITE}/terms" style="color: #{P::FAINT};">Terms</a> &middot; <a href="#{WEBSITE}/privacy" style="color: #{P::FAINT};">Privacy</a></p>
        </div>
      </body>
      </html>
      HTML
    end

    private def console_item : String
      url = EmailService.console_url
      url ? %(<li><a href="#{HTML.escape(url)}" style="#{LINK}">Open the console</a></li>) : ""
    end

    private def console_button : String
      url = EmailService.console_url
      return "" unless url
      %(<div style="padding: 12px 0;"><a href="#{HTML.escape(url)}" style="#{BUTTON}">Open the console</a></div>)
    end

    # :nodoc: public only so the specs can check their links.
    def build_welcome_body(username : String) : String
      render_layout("Welcome to JoobQ", username) do
        <<-HTML
          <p>Welcome to JoobQ! Your account has been created and you're ready to start monitoring your background job queues.</p>

          <h3 style="#{H3}">Getting Started</h3>
          <ol style="line-height: 1.8;">
            <li><strong>Connect your Redis instance</strong> - Configure your JoobQ workers to point to your Redis server</li>
            <li><strong>Use the console</strong> - Monitor queue health, job throughput, and error rates in real-time</li>
            <li><strong>Explore Queue Analytics</strong> - Drill into per-queue percentile latency (p50, p95, p99)</li>
            <li><strong>Set Up Alerts</strong> - Configure threshold alerts for error rates, queue depth, and latency</li>
          </ol>

          <h3 style="#{H3}">Helpful Links</h3>
          <ul style="line-height: 1.8;">
            #{console_item}
            <li><a href="#{WEBSITE}/docs/quickstart.html" style="#{LINK}">Quickstart</a></li>
            <li><a href="#{WEBSITE}/pricing" style="#{LINK}">View Plans</a></li>
          </ul>

          <p>If you have any questions or feedback, don't hesitate to write to us at <a href="#{CONTACT}" style="#{LINK}">sales@joobq.io</a>.</p>

          <p>Happy monitoring!<br>The JoobQ Team</p>
        HTML
      end
    end

    def build_beta_invite_body(username : String) : String
      render_layout("You're In! JoobQ Beta", username) do
        <<-HTML
          <p>You've been invited to the <strong>JoobQ Beta Program</strong>. You now have full access to all Pro features for 30 days at no cost.</p>

          <h3 style="#{H3}">What's Included</h3>
          <ul style="line-height: 1.8;">
            <li>Advanced percentile analytics (p50, p95, p99)</li>
            <li>Real-time alerting with configurable thresholds</li>
            <li>Per-queue health monitoring and drill-down</li>
            <li>Job batching, rate limiting, and unique jobs</li>
            <li>CSV/JSON data export</li>
          </ul>

          <h3 style="#{H3}">We Want Your Feedback</h3>
          <p>As a beta user, your feedback is invaluable. Please share your experience, report any issues, or suggest features by writing to <a href="#{CONTACT}" style="#{LINK}">sales@joobq.io</a>.</p>

          #{console_button}
          <p>Thank you for being an early adopter!<br>The JoobQ Team</p>
        HTML
      end
    end

    def build_subscription_body(username : String, plan : String) : String
      render_layout("Subscription Confirmed", username) do
        <<-HTML
          <p>Your <strong>JoobQ #{HTML.escape(plan.capitalize)}</strong> subscription is now active. You have full access to all #{HTML.escape(plan.capitalize)} plan features.</p>

          <h3 style="#{H3}">Your Plan</h3>
          <div style="background: #{P::TINT}; border: 1px solid #{P::LINE}; border-radius: 8px; padding: 20px; margin: 15px 0;">
            <p style="margin: 0; font-size: 18px; font-weight: 600; color: #{P::INK};">JoobQ #{HTML.escape(plan.capitalize)}</p>
            <p style="margin: 5px 0 0; color: #{P::MUTED};">All Pro features included</p>
          </div>

          <h3 style="#{H3}">Manage Your Subscription</h3>
          <p>You can manage your subscription, update payment methods, or view invoices through the <a href="#{PORTAL}" style="#{LINK}">licence portal</a>.</p>

          <p>Thank you for choosing JoobQ!<br>The JoobQ Team</p>
        HTML
      end
    end
  end
end
