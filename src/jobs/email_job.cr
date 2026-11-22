struct EmailJob
  include JoobQ::Job

  @queue = "email"
  @retries = 3
  @max_retries = 3
  @expires = 1.day.from_now.to_unix_ms

  property email : String = ""
  property username : String = ""
  property template : String = "welcome"

  def initialize
  end

  def initialize(@email : String, @username : String, @template : String = "welcome")
  end

  def perform
    return if email.empty?

    service = JoobQUI::EmailService.new

    case template
    when "welcome"
      service.send_welcome_email(email, username)
    when "beta_invite"
      service.send_beta_invite_email(email, username)
    when "subscription"
      service.send_subscription_confirmation_email(email, username, "pro")
    else
      Log.warn { "Unknown email template: #{template}" }
    end
  rescue ex
    # No address in the log: the template and the kind of failure are enough to find the job.
    Log.error { "EmailJob failed (#{template}): #{ex.class.name}" }
    raise ex
  end
end
