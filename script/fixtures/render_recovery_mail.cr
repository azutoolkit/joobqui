# Writes both control-plane account emails (verify, reset) as HTML and plain text, with a sample link, so they can be
# looked at without SMTP. Run through script/render-recovery-mail.
require "file_utils"
require "../../src/services/control_plane/recovery_mail"

dir = ARGV[0]? || "tmp/mail-preview"
FileUtils.mkdir_p(dir)
token = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
{"verify", "reset"}.each do |purpose|
  mail = JoobQUI::ControlPlane::RecoveryMail.render(purpose, "https://app.joobq.io/ui/?recovery=#{purpose}#token=#{token}", "ada@example.com", "support@joobq.io")
  File.write(File.join(dir, "#{purpose}.html"), mail.html)
  File.write(File.join(dir, "#{purpose}.txt"), "Subject: #{mail.subject}\n\n#{mail.text}")
  puts File.join(dir, "#{purpose}.html")
end
