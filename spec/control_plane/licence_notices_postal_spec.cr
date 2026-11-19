require "./support"

# The postal address in the footer of the Portal's licence and trial mails (every kind), HTML and text.
if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe JoobQUI::Licensing::LicenceNotices do
    db = DB.open(url + "?max_pool_size=2&checkout_timeout=5")
    Spec.after_suite { db.close }
    address = "JoobQ LLC, PO Box 100, Jersey City, NJ 07302"

    it "names the address in every kind of notice when one is configured" do
      notices = JoobQUI::Licensing::LicenceNotices.new(db, nil, "https://portal.example", "support@joobq.io", async: false, postal: address)
      JoobQUI::Licensing::LicenceNotices::SUBJECTS.keys.each do |kind|
        html, text = notices.render(JoobQUI::Licensing::LicenceNotices::Notice.new(kind, UUID.random, [{"Server", "https://srv.example"}]), "Acme")
        html.should contain(address)
        text.should contain("\n#{address}\n")
      end
    end

    it "does not carry one when none is configured" do
      notices = JoobQUI::Licensing::LicenceNotices.new(db, nil, "https://portal.example", "support@joobq.io", async: false)
      JoobQUI::Licensing::LicenceNotices::SUBJECTS.keys.each do |kind|
        html, text = notices.render(JoobQUI::Licensing::LicenceNotices::Notice.new(kind, UUID.random, [] of {String, String}), "Acme")
        html.should_not contain("Jersey City")
        text.should_not contain("Jersey City")
      end
    end

    it "reads it from the environment" do
      notices = JoobQUI::Licensing::LicenceNotices.from_env(db, "https://portal.example",
        {"SMTP_HOST" => "smtp.example", "SMTP_USERNAME" => "mailer", "SMTP_PASSWORD" => "secret", "JOOBQUI_MAIL_POSTAL_ADDRESS" => address}).not_nil!
      html, _text = notices.render(JoobQUI::Licensing::LicenceNotices::Notice.new("trial_ended", UUID.random, [] of {String, String}), "Acme")
      html.should contain(address)
    end
  end
end
