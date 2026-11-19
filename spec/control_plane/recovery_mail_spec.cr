require "spec"
require "html"
require "../../src/services/control_plane/recovery_mail"

private alias Mail = JoobQUI::ControlPlane::RecoveryMail

private TOKEN = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

private def link(purpose : String) : String
  "https://app.joobq.io/ui/?recovery=#{purpose}#token=#{TOKEN}"
end

describe JoobQUI::ControlPlane::RecoveryMail do
  it "words the verification email" do
    mail = Mail.render("verify", link("verify"), "ada@example.com", "support@joobq.io")
    mail.subject.should eq("Confirm your JoobQ email address")
    mail.html.should contain("Email verification")
    mail.html.should contain("Confirm your email address</h1>")
    mail.html.should contain("Verify email address")
    mail.html.should contain("<strong>24 hours</strong>")
    mail.html.should contain("Confirm your email to finish setting up JoobQ.")
    mail.html.should contain("No account is activated without this link and its password.")
    mail.html.should contain("You will be asked for the password you chose when you signed up.")
    mail.text.should contain("This link expires in 24 hours and can be used once.")
  end

  it "words the password reset email" do
    mail = Mail.render("reset", link("reset"), "ada@example.com", "support@joobq.io")
    mail.subject.should eq("Reset your JoobQ password")
    mail.html.should contain("Password reset")
    mail.html.should contain("Reset your password</h1>")
    mail.html.should contain(">Reset password</a>")
    mail.html.should contain("<strong>30 minutes</strong>")
    mail.html.should contain("Changing your password signs you out of every other session.")
    mail.html.should contain("Never share this link with anyone.")
    mail.text.should contain("This link expires in 30 minutes and can be used once.")
  end

  it "words the account-exists email, which carries a sign-in link and no token" do
    mail = Mail.render("exists", "https://app.joobq.io/ui/", "ada@example.com", "support@joobq.io")
    mail.subject.should eq("You already have a JoobQ account")
    mail.html.should contain("You already have an account</h1>")
    mail.html.should contain(">Sign in</a>")
    mail.html.should_not contain("token=")
    mail.text.should contain("ada@example.com")
    mail.text.should contain("Nothing was changed on your account.")
  end

  it "puts the link in the button, the Outlook button, the fallback and the text part" do
    {"verify", "reset"}.each do |purpose|
      mail = Mail.render(purpose, link(purpose), "ada@example.com", "support@joobq.io")
      escaped = HTML.escape(link(purpose))
      mail.html.scan(%(href="#{escaped}")).size.should eq(3) # VML roundrect, button, fallback
      mail.html.should contain(">#{escaped}</a>")
      mail.html.should contain("v:roundrect")
      mail.text.should contain("\n#{link(purpose)}\n")
    end
  end

  it "names the account and the support address" do
    mail = Mail.render("verify", link("verify"), "ada@example.com", "help@example.org")
    mail.html.should contain("<strong style=\"color:#171717\">ada@example.com</strong>")
    mail.html.should contain(%(href="mailto:help@example.org"))
    mail.text.should contain("ada@example.com")
    mail.text.should contain("help@example.org")
  end

  it "escapes everything it interpolates" do
    hostile = %("><script>alert(1)</script>@example.com)
    mail = Mail.render("reset", %(https://app.joobq.io/ui/?a="><img src=x>), hostile, %(x"><b>@example.com))
    mail.html.should_not contain("<script>")
    mail.html.should_not contain("<img")
    mail.html.should_not contain("<b>")
    mail.html.should contain("&lt;script&gt;")
  end

  it "has a text part without markup" do
    {"verify", "reset"}.each do |purpose|
      text = Mail.render(purpose, link(purpose), "ada@example.com", "support@joobq.io").text
      text.should_not match(/<[a-z\/!]/i)
      text.should_not contain("&amp;")
      text.should contain("Didn't request this?")
      text.should contain("JoobQ · Type-safe job queues & durable workflows")
    end
  end

  it "refuses an unknown purpose" do
    expect_raises(ArgumentError) { Mail.render("delete", link("x"), "ada@example.com", "support@joobq.io") }
  end

  describe "the postal address" do
    address = "JoobQ LLC, PO Box 100, Jersey City, NJ 07302"

    it "closes the HTML and the text of every account mail when one is given" do
      {"verify", "reset", "exists"}.each do |purpose|
        mail = Mail.render(purpose, link(purpose), "ada@example.com", "support@joobq.io", address)
        mail.html.should contain(address)
        mail.text.should contain("\n#{address}\n")
      end
    end

    it "treats an empty address like none" do
      mail = Mail.render("verify", link("verify"), "ada@example.com", "support@joobq.io", "")
      mail.text.should eq(Mail.render("verify", link("verify"), "ada@example.com", "support@joobq.io").text)
      mail.html.should_not contain("<br>\n           <br>")
    end

    it "is not in a mail without one" do
      mail = Mail.render("verify", link("verify"), "ada@example.com", "support@joobq.io")
      mail.html.should_not contain("Jersey City")
      mail.text.should_not contain("Jersey City")
      Mail.render("verify", link("verify"), "ada@example.com", "support@joobq.io", nil).text.should eq(mail.text)
    end

    it "is escaped in the HTML" do
      mail = Mail.render("reset", link("reset"), "ada@example.com", "support@joobq.io", %(<script>alert(1)</script> Box 1))
      mail.html.should_not contain("<script>")
      mail.html.should contain("&lt;script&gt;")
    end

    it "is read from JOOBQUI_MAIL_POSTAL_ADDRESS, trimmed, on one line and cut to 200 characters" do
      Mail.postal_address({"JOOBQUI_MAIL_POSTAL_ADDRESS" => "  #{address}  "}).should eq(address)
      Mail.postal_address({"JOOBQUI_MAIL_POSTAL_ADDRESS" => "Box 1\r\nBcc: x@example.com\tJersey City"}).should eq("Box 1 Bcc: x@example.com Jersey City")
      Mail.postal_address({"JOOBQUI_MAIL_POSTAL_ADDRESS" => "Box 1\u2028Jersey City\u2029NJ"}).should eq("Box 1 Jersey City NJ")
      Mail.postal_address({"JOOBQUI_MAIL_POSTAL_ADDRESS" => "x" * 500}).not_nil!.size.should eq(200)
    end

    it "is nil when the variable is missing or blank" do
      Mail.postal_address({} of String => String).should be_nil
      Mail.postal_address({"JOOBQUI_MAIL_POSTAL_ADDRESS" => "   "}).should be_nil
    end
  end
end
