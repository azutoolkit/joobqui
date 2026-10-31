require "../../src/joobqui"
require "../api/support"

describe JoobQUI::Migrations do
  before_each do
    JoobQUI.migrate!
  end

  it "has put a role column on accounts, that new accounts fill with viewer" do
    tag = Random.rand(1_000_000)
    JoobQUI::AccountService.new.create("mig-#{tag}@example.com", "mig#{tag}", "Passw0rd!mig1")
    begin
      JoobQUI::AccountRecord.find_by!(email: "mig-#{tag}@example.com").access.should eq(JoobQUI::Api::Role::Viewer)
    ensure
      JoobQUI::AccountRecord.find_by(email: "mig-#{tag}@example.com").try(&.delete!)
    end
  end
end
