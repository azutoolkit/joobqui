require "../../src/joobqui"
require "../api/support"

# The join tokens of workers in PostgreSQL (`WorkerJoinTokenRepository`): hashes only, a use noted once a minute.
describe JoobQUI::WorkerJoinTokenRepository do
  before_each { JoobQUI.migrate! }

  it "keeps the hash, finds by it, notes a use at most once a minute, and revokes once" do
    repo = JoobQUI::WorkerJoinTokenRepository.new
    hash = Random::Secure.hex(32)
    token = repo.create("edge-#{hash[0, 6]}", hash, "ab12", "admin@example.com", Time.utc + 2.days, 1_000).should_not be_nil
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

  # Fibers of one process: they meet the repository's own mutex and then the advisory lock. Two instances racing (where
  # only the advisory lock stands between them) are not exercised here.
  it "counts the active tokens and adds one in one step: parallel creations never pass the limit" do
    repo = JoobQUI::WorkerJoinTokenRepository.new
    made = [] of JoobQUI::Api::WorkerJoin::Token
    limit = repo.active_count + 3
    done = Channel(JoobQUI::Api::WorkerJoin::Token?).new
    10.times do |i|
      spawn { done.send(repo.create("race-#{i}", Random::Secure.hex(32), "ab12", "admin@example.com", nil, limit)) }
    end
    10.times { done.receive.try { |token| made << token } }
    made.size.should eq(3)
    repo.active_count.should eq(limit)
    # A revoked or expired token makes room; the count is done in SQL.
    repo.revoke(made.first.id)
    expired = repo.create("expired", Random::Secure.hex(32), "ab12", "admin@example.com", Time.utc - 1.second, limit + 1).should_not be_nil
    made << expired
    repo.create("room", Random::Secure.hex(32), "ab12", "admin@example.com", nil, limit).try { |token| made << token }.should_not be_nil
  ensure
    made.try &.each { |token| JoobQUI::WorkerJoinTokenRecord.find(token.id).try(&.delete!) }
  end

  it "lists every active token, however old, before the most recent revoked or expired ones" do
    repo = JoobQUI::WorkerJoinTokenRepository.new
    made = [] of JoobQUI::Api::WorkerJoin::Token
    old = repo.create("old-active", Random::Secure.hex(32), "ab12", "admin@example.com", nil, Int32::MAX).not_nil!
    made << old
    (JoobQUI::Api::WorkerJoin::HISTORY + 5).times do |i|
      token = repo.create("revoked-#{i}", Random::Secure.hex(32), "ab12", "admin@example.com", nil, Int32::MAX).not_nil!
      made << token
      repo.revoke(token.id)
    end
    listed = repo.list
    listed.first(repo.active_count).all?(&.active?).should be_true
    listed.map(&.id).should contain(old.id)
    listed.count { |token| !token.active? }.should eq(JoobQUI::Api::WorkerJoin::HISTORY)
    listed.map(&.id).should contain(made.last.id)
  ensure
    made.try &.each { |token| JoobQUI::WorkerJoinTokenRecord.find(token.id).try(&.delete!) }
  end
end
