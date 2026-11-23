require "html"

module JoobQUI::Licensing
  # Mails an organization's admins (and, for copy signals, the platform admins) when something happens to the
  # organization's licence that they should be able to stop: a server connected, reconnected (its credentials replaced)
  # or enrolled by token, an enrollment token made, more instances running under one licence than its tier expects.
  #
  # Best effort: the action is already committed when a notice goes out, and a mail that cannot be sent is logged as one
  # line without addresses or secrets and never fails it. Sent from a fiber unless `async` is false (specs).
  class LicenceNotices
    Log = ::Log.for("joobqui.licensing.notices")
    alias R = JoobQUI::ControlPlane::RecoveryMail

    record Notice, kind : String, organization_id : UUID, facts : Array({String, String}), platform : Bool = false

    SUBJECTS = {
      "connected"      => "A self-hosted server was connected to your JoobQ licence",
      "reconnected"    => "A self-hosted server was reconnected to your JoobQ licence",
      "enrolled"       => "A self-hosted server connected with an enrollment token",
      "token_created"  => "An enrollment token was created for your JoobQ licence",
      "anomaly"        => "More instances than expected are running under a JoobQ licence",
      "trial_started"  => "Your 14-day JoobQ Pro trial has started",
      "trial_ending"   => "Your JoobQ Pro trial ends in 3 days",
      "trial_ended"    => "Your JoobQ Pro trial has ended",
      "payment_failed" => "The payment for your JoobQ licence failed",
      "licence_lapsed" => "Your JoobQ licence is no longer active",
    }

    TRIAL_KINDS = {"trial_started", "trial_ending", "trial_ended"}
    # About the subscription itself. Stripe mails the payer; these reach every admin of the organization, who are the
    # ones whose console locks.
    BILLING_KINDS = {"payment_failed", "licence_lapsed"}

    INTROS = {
      "connected"      => "A self-hosted server was connected to {organization}. It can now check in under the organization's licence, and its users can sign in with JoobQ.",
      "reconnected"    => "A self-hosted server was reconnected to {organization}. It received new credentials: the server that ran at this address before stops being licensed.",
      "enrolled"       => "A self-hosted server connected itself to {organization} with an enrollment token.",
      "token_created"  => "An enrollment token was created for {organization}. Any server that has it can connect itself to the organization's licence until it expires or is used up.",
      "anomaly"        => "The licence of a server of {organization} is used by more instances at the same time than its tier expects, or from more than one network. Replicas and blue/green deploys can explain it; a copy of the server's data volume can too.",
      "trial_started"  => "The 14-day JoobQ Pro trial of {organization} has started. Connect one self-hosted server to the organization (Sign in with JoobQ on the server's setup page, then approve it on the licensing page): it then runs the console, the SDK gateway and JoobQ Pro until the trial ends.",
      "trial_ending"   => "The JoobQ Pro trial of {organization} ends in 3 days. After that the console locks and new JoobQ Pro work (starting workflows, workflow schedules, batches) is refused; workers keep running plain jobs and runs in flight finish. Choose a plan and connect the server to keep everything; its data and settings stay.",
      "trial_ended"    => "The JoobQ Pro trial of {organization} has ended. The console is locked and new JoobQ Pro work is refused; workers keep running plain jobs. Choose a plan and connect the server from its Settings page to open it again; its data and settings stay.",
      "payment_failed" => "The renewal payment for the JoobQ licence of {organization} failed. Nothing changes yet: the licence stays active until the date below while the payment is retried. Update the payment method on the licensing page to keep it.",
      "licence_lapsed" => "The JoobQ licence of {organization} is no longer active: the subscription was cancelled, refunded, or its payment was not made in time. The console of its servers is locked and new JoobQ Pro work is refused once the Pro key runs out; workers keep running plain jobs, and data and settings stay. Choose a plan on the licensing page to open it again.",
    }

    getter mailer : JoobQUI::SmtpClient?

    def initialize(@db : DB::Database, @mailer : JoobQUI::SmtpClient?, @portal : String, @support : String = JoobQUI::ControlPlane::RecoveryMail::SUPPORT, @async : Bool = true, @postal : String? = nil)
    end

    # From `SMTP_*`, like the account mails; nil when no SMTP host is configured (notices are then not sent).
    def self.from_env(db : DB::Database, portal : String, env = ENV) : LicenceNotices?
      host = env["SMTP_HOST"]?.try(&.strip.presence) || return nil
      support = env["SMTP_FROM"]?.try(&.strip.presence) || JoobQUI::ControlPlane::RecoveryMail::SUPPORT
      mailer = JoobQUI::SmtpClient.new(host, (env["SMTP_PORT"]? || "587").to_i, JoobQUI::Identity::Settings.secret(env, "SMTP_USERNAME"),
        JoobQUI::Identity::Settings.secret(env, "SMTP_PASSWORD"), support, "JoobQ")
      new(db, mailer, portal, support, postal: R.postal_address(env))
    end

    def notify(notice : Notice) : Nil
      if @async
        spawn(name: "joobqui-licence-notice") { deliver(notice) }
      else
        deliver(notice)
      end
    end

    def deliver(notice : Notice) : Nil
      mailer = @mailer || return
      organization = @db.query_one?("SELECT name FROM organizations WHERE id=$1", notice.organization_id, as: String) || "your organization"
      recipients = admins(notice.organization_id)
      recipients.concat(platform_admins) if notice.platform
      subject = SUBJECTS[notice.kind]? || return
      html, text = render(notice, organization)
      failures = 0
      recipients.uniq.each do |email|
        begin
          JoobQUI::SmtpClient.retrying { mailer.deliver(email, subject, html, text) }
        rescue JoobQUI::SmtpClient::Error | IO::Error | Socket::Error
          failures += 1
        end
      end
      Log.warn { "licence_notice_delivery_failed kind=#{notice.kind} failures=#{failures}" } if failures > 0
    rescue ex
      # Never fails the action: one line, no addresses.
      Log.warn { "licence_notice_failed kind=#{notice.kind} (#{ex.class.name})" }
    end

    private def admins(org : UUID) : Array(String)
      @db.query_all(
        "SELECT a.email FROM organization_memberships m JOIN accounts a ON a.id=m.account_id " \
        "WHERE m.organization_id=$1 AND m.role='admin' AND a.active=true ORDER BY a.id LIMIT 50",
        org, as: String)
    end

    private def platform_admins : Array(String)
      @db.query_all("SELECT email FROM accounts WHERE platform_admin=true AND active=true ORDER BY id DESC LIMIT 20", as: String)
    end

    def render(notice : Notice, organization : String) : {String, String}
      subject = SUBJECTS[notice.kind]
      intro = INTROS[notice.kind].sub("{organization}", organization)
      link = "#{@portal}/ui/licensing"
      trial = TRIAL_KINDS.includes?(notice.kind)
      billing = BILLING_KINDS.includes?(notice.kind)
      eyebrow = trial ? "JoobQ Pro trial" : (billing ? "Billing" : "Self-hosted licence")
      action = trial ? "See plans and licensing" : (billing ? "Open licensing and billing" : "Review connected servers")
      rows = notice.facts.join do |label, value|
        %(<tr><td style="padding:4px 12px 4px 0;font:400 13px/1.5 #{R::FONT};color:#{R::FAINT};white-space:nowrap">#{HTML.escape(label)}</td>) +
          %(<td style="padding:4px 0;font:400 13px/1.5 #{R::MONO};color:#{R::INK};word-break:break-all">#{HTML.escape(value)}</td></tr>)
      end
      card = <<-HTML
         <p style="margin:0 0 10px;font:600 12px/1.4 #{R::FONT};letter-spacing:.08em;text-transform:uppercase;color:#{R::ACCENT}">#{eyebrow}</p>
         <h1 style="margin:0 0 14px;font:700 22px/1.3 #{R::FONT};color:#{R::INK}">#{HTML.escape(subject)}</h1>
         <p style="margin:0 0 20px;font:400 15px/1.6 #{R::FONT};color:#{R::MUTED}">#{HTML.escape(intro)}</p>
         <table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 24px">#{rows}</table>
         #{R.button(link, action, 240)}
        HTML
      note = if trial
               HTML.escape("You get this mail because you are an admin of #{organization} on JoobQ. A trial is used once per organization, and it sends three notices, each once: at its start, three days before its end and at its end. Reply to this mail to stop them.")
             elsif billing
               HTML.escape("You get this mail because you are an admin of #{organization} on JoobQ. It is a service notice about the organization's licence, sent once for this event.")
             else
               %(<strong style="color:#{R::INK}">Not you?</strong> #{HTML.escape("Disable the server on the licensing page (#{link}); it stops checking in at once. Then tell your team.")})
             end
      html = R.layout(subject, intro, card, note, @support, @postal)
      facts = notice.facts.join("\n") { |label, value| "#{label}: #{value}" }
      text = if trial
               "#{subject}\n\n#{intro}\n\n#{facts}\n\nSee plans and licensing: #{link}\n\nThe trial sends three notices, each once. Reply to this mail to stop them.\n"
             elsif billing
               "#{subject}\n\n#{intro}\n\n#{facts}\n\n#{action}: #{link}\n"
             else
               "#{subject}\n\n#{intro}\n\n#{facts}\n\nReview connected servers: #{link}\n\nNot you? Disable the server on the licensing page; it stops checking in at once.\n"
             end
      if postal = @postal.presence
        text += "\n#{postal}\n"
      end
      {html, text}
    end
  end
end
