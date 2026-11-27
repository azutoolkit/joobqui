require "html"

module JoobQUI::ControlPlane
  # The two account emails of the control plane (email verification and password reset), as a subject, an HTML body and
  # a plain-text alternative. The HTML is what email clients accept: one table layout with inline styles, no SVG, web
  # fonts or remote images (the brand mark is drawn with table cells), and a VML button for Outlook. Every value it is
  # given is escaped.
  module RecoveryMail
    record Message, subject : String, html : String, text : String

    # The light ("paper") palette of the console, the portal and the docs (frontend/assets/css/main.css); a later mail
    # (billing, licence) reuses it with `layout`. ACCENT is the brand's orange at the shade that carries white text and
    # reads on white (4.5:1 or more both ways).
    BG      = "#fafafa"
    SURFACE = "#ffffff"
    LINE    = "#e4e4e7"
    INK     = "#171717"
    MUTED   = "#52525b"
    FAINT   = "#5d626c"
    ACCENT  = "#c2410c"
    TINT    = "#f4f4f5"
    MARK    = "#0b0c0e"
    BAR     = "#f4f4f5"
    FONT    = "'Inter',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif"
    MONO    = "'JetBrains Mono',SFMono-Regular,Menlo,Consolas,monospace"

    HOME    = "https://app.joobq.io"
    TAGLINE = "JoobQ · Type-safe job queues & durable workflows"
    REASON  = "You received this email because this address was used on app.joobq.io."

    # The words of one email. `intro`, `expiry` and `security` are plain text; `{email}` in `intro` and the `bold`
    # phrase of `expiry` are set in bold in the HTML.
    private record Copy, subject : String, preheader : String, eyebrow : String, title : String, intro : String,
      button : String, button_width : Int32, expiry : String, bold : String, security : String

    COPY = {
      "verify" => Copy.new(
        subject: "Confirm your JoobQ email address",
        preheader: "Confirm your email to finish setting up JoobQ.",
        eyebrow: "Email verification",
        title: "Confirm your email address",
        intro: "Welcome to JoobQ. Confirm that {email} is your address to activate your account and continue to your organization. You will be asked for the password you chose when you signed up.",
        button: "Verify email address", button_width: 220,
        expiry: "This link expires in 24 hours and can be used once.", bold: "24 hours",
        security: "You can ignore this email. No account is activated without this link and its password."),
      "reset" => Copy.new(
        subject: "Reset your JoobQ password",
        preheader: "Reset your JoobQ password. The link is valid for 30 minutes.",
        eyebrow: "Password reset",
        title: "Reset your password",
        intro: "We received a request to reset the password for {email}. Choose a new password with the button below.",
        button: "Reset password", button_width: 180,
        expiry: "This link expires in 30 minutes and can be used once. Changing your password signs you out of every other session.", bold: "30 minutes",
        security: "Your password has not changed, and you can ignore this email. Never share this link with anyone."),
      # Sent when someone signs up with an address that already has an account: the answer to the caller is the same as
      # for a new address, so the owner is the one who learns of it. It carries no token.
      "exists" => Copy.new(
        subject: "You already have a JoobQ account",
        preheader: "Someone tried to sign up with your address. Nothing was changed.",
        eyebrow: "Account exists",
        title: "You already have an account",
        intro: "Someone, probably you, tried to sign up with {email}, which already has a JoobQ account. Sign in with the button below, or reset your password from the sign-in page if you forgot it.",
        button: "Sign in", button_width: 140,
        expiry: "Nothing was changed on your account.", bold: "Nothing was changed",
        security: "You can ignore this email. Nobody can reach your account without your password."),
      # An admin invited this address to their organization. `{organization}` is the organization's name, a text its
      # admins choose: it is cleaned and cut before it is set here, and the link leads only to this portal.
      "invitation" => Copy.new(
        subject: "You are invited to an organization on JoobQ",
        preheader: "An administrator invited you to join their organization on JoobQ.",
        eyebrow: "Invitation",
        title: "Join an organization on JoobQ",
        intro: "An administrator of the organization \"{organization}\" invited {email} to join it on the JoobQ portal. Sign in with this address (or create an account with it first), then accept the invitation.",
        button: "View invitation", button_width: 180,
        expiry: "This link expires in 7 days and can be used once. You join only if you accept it.", bold: "7 days",
        security: "You can ignore this email. Nothing changes unless you accept, and only an account with this address can."),
    }

    # The sender, and the address the mails name for support, when `SMTP_FROM` is not set (a portal that sells on a
    # live Stripe key refuses to start without it: `Licensing::LaunchChecks`).
    SUPPORT = "support@joobq.io"

    POSTAL_ADDRESS_ENV = "JOOBQUI_MAIL_POSTAL_ADDRESS"
    POSTAL_ADDRESS_MAX = 200

    # The postal address the footer of every Portal mail names (commercial mail must carry one): one line, control and
    # invisible characters and line or paragraph separators turned into spaces, at most 200 characters; nil when the variable is missing or blank.
    def self.postal_address(env = ENV) : String?
      raw = env[POSTAL_ADDRESS_ENV]? || return nil
      line = raw.gsub(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+/, " ").strip
      line = line[0, POSTAL_ADDRESS_MAX].strip if line.size > POSTAL_ADDRESS_MAX
      line.presence
    end

    # A name someone else chose, made safe to print in a mail: no control or invisible characters, no address or
    # link to click (dots, slashes, colons and at signs become spaces), at most 60 characters.
    def self.plain_name(name : String) : String
      cleaned = name.gsub(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+/, " ").gsub(/[.\/:@<>"\\{}]+/, " ").squeeze(' ').strip
      cleaned = cleaned[0, 60].strip if cleaned.size > 60
      cleaned.presence || "an organization"
    end

    # `purpose` is `verify`, `reset` or `exists`; `link` the single-use link; `email` the account's address; `support` the
    # address named in the footer; `postal` the postal address named under it (none when nil).
    def self.render(purpose : String, link : String, email : String, support : String, postal : String? = nil, organization : String? = nil) : Message
      copy = COPY[purpose]? || raise ArgumentError.new("Unknown recovery mail purpose: #{purpose}")
      copy = copy.copy_with(intro: copy.intro.sub("{organization}", RecoveryMail.plain_name(organization || "an organization")))
      Message.new(copy.subject, html(copy, link, email, support, postal), text(copy, link, email, support, postal))
    end

    private def self.html(copy : Copy, link : String, email : String, support : String, postal : String?) : String
      intro = HTML.escape(copy.intro).sub("{email}", %(<strong style="color:#{INK}">#{HTML.escape(email)}</strong>))
      expiry = HTML.escape(copy.expiry).sub(HTML.escape(copy.bold), "<strong>#{HTML.escape(copy.bold)}</strong>")
      security = %(<strong style="color:#{INK}">Didn't request this?</strong> #{HTML.escape(copy.security)})
      layout(copy.subject, copy.preheader, <<-HTML, security, support, postal)
         <p style="margin:0 0 10px;font:600 12px/1.4 #{FONT};letter-spacing:.08em;text-transform:uppercase;color:#{ACCENT}">#{HTML.escape(copy.eyebrow)}</p>
         <h1 style="margin:0 0 14px;font:700 24px/1.3 #{FONT};color:#{INK};letter-spacing:-0.015em">#{HTML.escape(copy.title)}</h1>
         <p style="margin:0 0 24px;font:400 15px/1.6 #{FONT};color:#{MUTED}">#{intro}</p>
         #{button(link, copy.button, copy.button_width)}
         <p style="margin:20px 0 0;font:400 13px/1.6 #{FONT};color:#{FAINT}">#{expiry}</p>
         <div style="margin:28px 0 0;padding:16px 0 0;border-top:1px solid #{LINE}">
          <p style="margin:0 0 8px;font:400 13px/1.6 #{FONT};color:#{FAINT}">Button not working? Paste this link into your browser:</p>
          <p style="margin:0;padding:10px 12px;background:#{TINT};border-radius:6px;font:400 12px/1.5 #{MONO};color:#{ACCENT};word-break:break-all"><a href="#{HTML.escape(link)}" style="color:#{ACCENT};text-decoration:none">#{HTML.escape(link)}</a></p>
         </div>
        HTML
    end

    # The button, in the accent: a VML roundrect for Outlook on Windows (which ignores padding on links), a padded link
    # elsewhere.
    def self.button(link : String, label : String, width : Int32) : String
      href = HTML.escape(link)
      text = HTML.escape(label)
      <<-HTML.chomp
        <!--[if mso]><v:roundrect xmlns:v="urn:schemas-microsoft-com:vml" xmlns:w="urn:schemas-microsoft-com:office:word" href="#{href}" style="height:42px;v-text-anchor:middle;width:#{width}px" arcsize="15%" stroke="f" fillcolor="#{ACCENT}"><w:anchorlock/><center style="color:#ffffff;font-family:'Segoe UI',Arial,sans-serif;font-size:15px;font-weight:600">#{text}</center></v:roundrect><![endif]-->
           <!--[if !mso]><!--><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td style="border-radius:6px;background:#{ACCENT}">
             <a href="#{href}" style="display:inline-block;padding:13px 26px;font:600 15px/1 #{FONT};color:#ffffff;text-decoration:none;border-radius:6px">#{text}</a></td></tr></table><!--<![endif]-->
        HTML
    end

    # The page around a card: hidden preheader, brand header, the card (`card` is HTML), the note under it (`note` is
    # HTML) and the footer.
    def self.layout(subject : String, preheader : String, card : String, note : String, support : String, postal : String? = nil) : String
      address = (line = postal.presence) ? "#{HTML.escape(line)}<br>\n           " : ""
      <<-HTML
        <!doctype html><html lang="en" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="color-scheme" content="light"><meta name="supported-color-schemes" content="light"><title>#{HTML.escape(subject)}</title></head>
        <body style="margin:0;padding:0;background:#{BG};-webkit-text-size-adjust:100%">
        <div style="display:none;max-height:0;overflow:hidden;opacity:0">#{HTML.escape(preheader)}</div>
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#{BG}"><tr><td align="center" style="padding:32px 16px">
         <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:600px">
          <tr><td style="padding:0 4px 20px">#{mark}</td></tr>
          <tr><td style="background:#{SURFACE};border:1px solid #{LINE};border-radius:8px;padding:36px 36px 32px">
        #{card}
          </td></tr>
          <tr><td style="padding:20px 4px 0">
           <p style="margin:0 0 16px;font:400 13px/1.6 #{FONT};color:#{MUTED}">#{note}</p>
           <p style="margin:0;font:400 12px/1.6 #{FONT};color:#{FAINT}">#{HTML.escape(TAGLINE)}<br>
           <a href="#{HOME}" style="color:#{FAINT}">app.joobq.io</a> · <a href="mailto:#{HTML.escape(support)}" style="color:#{FAINT}">#{HTML.escape(support)}</a><br>
           #{address}#{HTML.escape(REASON)}</p>
          </td></tr>
         </table></td></tr></table></body></html>
        HTML
    end

    # The brand mark (a dark square with three light bars) and the wordmark, in table cells so it shows with
    # images off.
    private def self.mark : String
      bars = {10, 16, 7}.join { |width| %(<tr><td style="padding:0 0 3px 0;line-height:0;font-size:0"><div style="width:#{width}px;height:3px;background:#{BAR}"></div></td></tr>) }
      <<-HTML.chomp
        <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
            <td style="width:30px;height:30px;background:#{MARK};border-radius:7px;vertical-align:middle;padding:0 0 0 7px">
              <table role="presentation" cellpadding="0" cellspacing="0" border="0">#{bars}</table></td>
            <td style="padding-left:10px;font:600 18px/1 #{FONT};color:#{INK};letter-spacing:-0.01em">JoobQ</td></tr></table>
        HTML
    end

    private def self.text(copy : Copy, link : String, email : String, support : String, postal : String?) : String
      <<-TEXT
        #{copy.eyebrow.upcase}

        #{copy.title}

        #{copy.intro.sub("{email}", email)}

        #{copy.button}:
        #{link}

        #{copy.expiry}

        Didn't request this? #{copy.security}

        --
        #{TAGLINE}
        #{HOME} · #{support}
        #{(line = postal.presence) ? "#{line}\n" : ""}#{REASON}

        TEXT
    end
  end
end
