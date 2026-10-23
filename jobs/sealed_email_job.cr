require "../src/crypto/fields"

# A welcome email whose recipient address and message are kept sealed (AES-256-GCM) while the job waits in Redis,
# after a retry, and in the dead-letter set; see `JoobQUI::Crypto::Fields`. Needs JOOBQUI_PAYLOAD_KEY to be set
# wherever the job is enqueued and wherever it runs. The names in `Sealed.new` are part of the stored value: keep
# them if the class or the property is renamed.
struct SealedEmailJob
  include JoobQ::Job

  @queue = "email"
  @retries = 3

  @[JSON::Field(converter: JoobQUI::Crypto::Fields::Sealed.new("SealedEmailJob", "email"))]
  property email : String = ""
  property template : String = "welcome"
  @[JSON::Field(converter: JoobQUI::Crypto::Fields::Sealed.new("SealedEmailJob", "note"))]
  property note : String = ""

  def initialize
  end

  def initialize(@email : String, @template : String = "welcome", @note : String = "")
  end

  def perform
    return if email.empty?

    JoobQUI::EmailService.new.send_welcome_email(email, email.partition('@').first) if template == "welcome"
  end
end
