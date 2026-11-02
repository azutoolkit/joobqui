require "./support"

private class FixedAuthenticator < JoobQUI::Api::Authenticator
  def initialize(@principal : JoobQUI::Api::Principal?)
  end

  def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
    @principal
  end
end

private def context : HTTP::Server::Context
  HTTP::Server::Context.new(HTTP::Request.new("GET", "/api/v1/queues"), HTTP::Server::Response.new(IO::Memory.new))
end

describe JoobQUI::Api::AzuAuthenticator do
  it "gives Azu's stage the principal the API's authenticator found, in the terms Azu reads" do
    principal = JoobQUI::Api::Principal.new("ada", cookie: true, role: JoobQUI::Api::Role::Operator, enrolling: true)
    found = JoobQUI::Api::AzuAuthenticator.new(FixedAuthenticator.new(principal)).authenticate(context).not_nil!

    found.id.should eq "ada"
    found.roles.to_a.should eq ["operator"]
    found.auth_scheme.should eq :cookie
    found.enrolment_pending?.should be_true
    found.valid?(context).should be_true # a request is not refused for an ended session: only the live stream asks `alive?`
  end

  it "finds nobody when the API's authenticator does not, and a principal whose session ended is not valid" do
    JoobQUI::Api::AzuAuthenticator.new(FixedAuthenticator.new(nil)).authenticate(context).should be_nil

    ended = JoobQUI::Api::Principal.new("ada", cookie: true, alive: -> { false })
    ended.alive?.should be_false
    JoobQUI::Api::Principal.new("token:ab", cookie: false, env: true).auth_scheme.should eq :bearer
  end
end
