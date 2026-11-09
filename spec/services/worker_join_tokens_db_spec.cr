require "../../src/joobqui"
require "../api/support"

# The join tokens of workers in PostgreSQL (`WorkerJoinTokenRepository`): hashes only, a use noted once a minute.
describe JoobQUI::WorkerJoinTokenRepository do
  before_each { JoobQUI.migrate! }

  it "keeps the hash, finds by it, notes a use at most once a minute, and revokes once" do
    repo = JoobQUI::WorkerJoinTokenRepository.new
    hash = Random::Secure.hex(32)
    token = repo.create("edge-#{hash[0, 6]}", hash, "ab12", "admin@example.com", Time.utc + 2.days)
    token.status.should eq("active")
    token.hint.should eq("ab12")
    found = repo.find(hash).should_not be_nil
    found.hash.should eq(hash)
    found.token.id.should eq(token.id)
    repo.find(Random::Secure.hex(32)).should be_nil

    repo.touch(token.id, "10.0.0.7")
    first = repo.find(hash).not_nil!.token
    first.last_used_from.should eq("10.0.0.7")
    repo.touch(token.id, "10.0.0.8")
    repo.find(hash).not_nil!.token.last_used_from.should eq("10.0.0.7")
    repo.touch(token.id, "10.0.0.8", Time.utc + 2.minutes)
    repo.find(hash).not_nil!.token.last_used_from.should eq("10.0.0.8")

    active = repo.active_count
    revoked = repo.revoke(token.id).should_not be_nil
    revoked.status.should eq("revoked")
    at = revoked.revoked_at
    repo.revoke(token.id).not_nil!.revoked_at.should eq(at)
    repo.active_count.should eq(active - 1)
    repo.list.map(&.id).should contain(token.id)
    repo.revoke(-1_i64).should be_nil
  ensure
    token.try { |made| JoobQUI::WorkerJoinTokenRecord.find(made.id).try(&.delete!) }
  end
end
