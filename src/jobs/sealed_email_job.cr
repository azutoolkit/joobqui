# A welcome email whose recipient address and message are kept sealed (AES-256-GCM) while the job waits in Redis,
# after a retry, and in the dead-letter set: JoobQ's own `encrypted_property` (see `JoobQ::Encryption`) does the work,
# and a worker reads the plain values back before `perform` runs. Needs payload keys (JOOBQUI_PAYLOAD_KEYS) wherever the
# job is enqueued and wherever it runs; a worker with a queue of this class refuses to start without them.
#
# It has its own queue, `sealed_email`, because a queue runs one job class. It is not in `config/joobq.production.yml`:
# add the stanza shown there once the keys are set. `job_name` is part of the stored value's identity (the associated
# data): keep it if the class is renamed.
struct SealedEmailJob
  include JoobQ::Job

  @queue = "sealed_email"
  @retries = 3
  @max_retries = 3
  @expires = 1.day.from_now.to_unix_ms

  encrypted_property email : String = "", job_name: "SealedEmailJob"
  property template : String = "welcome"
  encrypted_property note : String = "", job_name: "SealedEmailJob"

  def initialize
  end

  def initialize(@email : String, @template : String = "welcome", @note : String = "")
  end

  def perform
    return if email.empty?

    JoobQUI::EmailService.new.send_welcome_email(email, email.partition('@').first) if template == "welcome"
  end
end
