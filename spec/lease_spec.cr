require "spec"
require "../src/services/api"

# A lease whose Redis can be taken away, to see what a leader does without it.
private class UnreliableLease < JoobQUI::Lease
  property down = false
  getter calls = 0

  def acquire : Bool
    @calls += 1
    raise ::Redis::ConnectionError.new("down") if @down
    super
  end

  def renew : Bool
    @calls += 1
    raise ::Redis::ConnectionError.new("down") if @down
    super
  end
end

# A lease whose every call takes 20 seconds on the injected clock.
private class SlowLease < JoobQUI::Lease
  property clock : Clock?

  def acquire : Bool
    super.tap { |held| clock.try(&.advance(20.seconds)) if held }
  end

  def renew : Bool
    super.tap { |held| clock.try(&.advance(20.seconds)) if held }
  end
end

private class Clock
  getter now = Time.instant

  def advance(by : Time::Span) : Nil
    @now += by
  end

  def proc : -> Time::Instant
    -> { @now }
  end
end

private def redis : ::Redis::PooledClient?
  return unless ENV["JOOBQ_ENV"]? == "test"

  pool = JoobQUI::RedisConfig.from_env.pool(4, 1.0)
  pool.ping == "PONG" ? pool : nil
rescue
  nil
end

private def unique(prefix : String) : String
  "spec-#{prefix}-#{Random::Secure.hex(4)}"
end

describe JoobQUI::Lease do
  it "is taken by one owner at a time" do
    pool = redis || pending!("Redis not reachable")
    name = unique("exclusive")
    first = JoobQUI::Lease.new(pool, name, 30.seconds)
    second = JoobQUI::Lease.new(pool, name, 30.seconds)
    begin
      first.acquire.should be_true
      second.acquire.should be_false
      first.acquire.should be_false # SET NX: even the owner has to renew, not acquire
      first.held?.should be_true
      second.held?.should be_false
      pool.pttl(first.key).should be > 0
      pool.pttl(first.key).should be <= 30_000
    ensure
      pool.del(first.key)
    end
  end

  it "uses random owner tokens that are not guessable" do
    pool = redis || pending!("Redis not reachable")
    owners = Array.new(20) { JoobQUI::Lease.new(pool, "x", 1.second).owner }
    owners.uniq.size.should eq(20)
    owners.each(&.size.should(eq(32)))
  end

  it "renews only for its owner, and extends the expiry" do
    pool = redis || pending!("Redis not reachable")
    name = unique("renew")
    mine = JoobQUI::Lease.new(pool, name, 30.seconds)
    other = JoobQUI::Lease.new(pool, name, 90.seconds)
    begin
      mine.renew.should be_false # nothing held yet
      mine.acquire.should be_true
      pool.pexpire(mine.key, 1_000)
      mine.renew.should be_true
      pool.pttl(mine.key).should be > 1_000
      other.renew.should be_false # not the owner: and it must not have extended anything
      pool.pttl(mine.key).should be <= 30_000
    ensure
      pool.del(mine.key)
    end
  end

  it "releases only for its owner" do
    pool = redis || pending!("Redis not reachable")
    name = unique("release")
    mine = JoobQUI::Lease.new(pool, name, 30.seconds)
    other = JoobQUI::Lease.new(pool, name, 30.seconds)
    begin
      mine.acquire
      other.release.should be_false
      mine.held?.should be_true
      mine.release.should be_true
      pool.get(mine.key).should be_nil
      mine.release.should be_false
      other.acquire.should be_true # free again
    ensure
      pool.del(mine.key)
    end
  end

  it "does not take back a lease that expired and passed to another owner" do
    pool = redis || pending!("Redis not reachable")
    name = unique("expired")
    old = JoobQUI::Lease.new(pool, name, 30.seconds)
    new = JoobQUI::Lease.new(pool, name, 30.seconds)
    begin
      old.acquire
      pool.del(old.key) # what the ttl running out does
      new.acquire.should be_true
      old.renew.should be_false
      old.release.should be_false
      new.held?.should be_true
    ensure
      pool.del(old.key)
    end
  end

  it "rejects a name or ttl that cannot work" do
    pool = JoobQUI::RedisConfig.new.pool(1, 1.0)
    expect_raises(ArgumentError) { JoobQUI::Lease.new(pool, " ", 1.second) }
    expect_raises(ArgumentError) { JoobQUI::Lease.new(pool, "x", 0.seconds) }
  end
end

describe JoobQUI::Leader do
  it "leads while it renews, and stops leading when the ttl passes without a successful renew" do
    pool = redis || pending!("Redis not reachable")
    clock = Clock.new
    lease = UnreliableLease.new(pool, unique("failsafe"), 30.seconds)
    leader = JoobQUI::Leader.new(lease, clock: clock.proc)
    begin
      leader.leader?.should be_false # nothing has run yet
      leader.tick.should be_true
      leader.leader?.should be_true

      lease.down = true
      clock.advance(10.seconds)
      leader.tick.should be_true # Redis is unreachable but the lease it holds is still within its ttl
      clock.advance(19.seconds)
      leader.tick.should be_true
      clock.advance(2.seconds)       # 31 seconds since the last successful renew
      leader.leader?.should be_false # without another tick: the clock alone ends it
      leader.tick.should be_false

      lease.down = false
      leader.tick.should be_true # the key is still ours in Redis, so it is renewed at once
      leader.leader?.should be_true
    ensure
      pool.del(lease.key)
    end
  end

  it "counts the ttl from the start of the renew, not from when the answer came back" do
    pool = redis || pending!("Redis not reachable")
    clock = Clock.new
    lease = SlowLease.new(pool, unique("slow"), 30.seconds)
    lease.clock = clock
    leader = JoobQUI::Leader.new(lease, clock: clock.proc)
    begin
      leader.tick.should be_true # began at t0; the answer came at t0 + 20
      leader.leader?.should be_true
      clock.advance(9.seconds) # t0 + 29
      leader.leader?.should be_true
      clock.advance(2.seconds) # t0 + 31: 11 seconds after the answer, but past the ttl counted from the start
      leader.leader?.should be_false
    ensure
      pool.del(lease.key)
    end
  end

  it "is not the leader when someone else holds the lease, and takes over when it is free" do
    pool = redis || pending!("Redis not reachable")
    name = unique("contest")
    clock = Clock.new
    a = JoobQUI::Leader.new(JoobQUI::Lease.new(pool, name, 30.seconds), clock: clock.proc)
    b = JoobQUI::Leader.new(JoobQUI::Lease.new(pool, name, 30.seconds), clock: clock.proc)
    begin
      a.tick.should be_true
      b.tick.should be_false
      b.leader?.should be_false
      a.tick.should be_true # renewing keeps it

      pool.del("joobqui:lease:#{name}") # a's lease expires
      b.tick.should be_true
      a.tick.should be_false # a learns at once that it has lost it, without waiting for the ttl
      a.leader?.should be_false
      b.leader?.should be_true
    ensure
      pool.del("joobqui:lease:#{name}")
    end
  end

  it "is never the leader when Redis was never reachable" do
    pool = JoobQUI::RedisConfig.new("localhost", 1).pool(1, 0.5) # nothing listens on port 1
    clock = Clock.new
    leader = JoobQUI::Leader.new(JoobQUI::Lease.new(pool, "unreachable", 30.seconds), clock: clock.proc)
    leader.tick.should be_false
    leader.leader?.should be_false
  end

  it "renews from its fiber, and on stop gives the lease up" do
    pool = redis || pending!("Redis not reachable")
    name = unique("fiber")
    ticks = ::Channel(Nil).new
    gate = ::Channel(Nil).new
    lease = UnreliableLease.new(pool, name, 30.seconds)
    sleeper = ->(_span : Time::Span, stop : ::Channel(Nil)) do
      ticks.send(nil)
      select
      when gate.receive?
      when stop.receive?
      end
      nil
    end
    leader = JoobQUI::Leader.new(lease, renew_every: 10.seconds, sleeper: sleeper)
    begin
      leader.start
      leader.leader?.should be_true # start decides before it returns
      ticks.receive                 # the fiber is now waiting out its first pause
      calls = lease.calls
      gate.send(nil) # let that pause end: the fiber renews
      ticks.receive  # and waits again
      lease.calls.should be > calls

      leader.stop
      leader.leader?.should be_false
      pool.get(lease.key).should be_nil # released, so another instance need not wait out the ttl
    ensure
      pool.del(lease.key)
    end
  end

  it "does not start again once stopped" do
    pool = redis || pending!("Redis not reachable")
    lease = JoobQUI::Lease.new(pool, unique("once"), 30.seconds)
    leader = JoobQUI::Leader.new(lease)
    begin
      leader.start
      leader.stop
      leader.start.leader?.should be_false
    ensure
      pool.del(lease.key)
    end
  end

  it "is registered by role for the metrics, and unknown roles are not leaders" do
    pool = redis || pending!("Redis not reachable")
    role = unique("role")
    begin
      JoobQUI::Leaders.leader?(role).should be_false
      JoobQUI::Leaders.states.has_key?(role).should be_false
      leader = JoobQUI::Leaders.start(role, pool)
      JoobQUI::Leaders.start(role, pool).should be(leader) # once per role
      JoobQUI::Leaders.leader?(role).should be_true
      JoobQUI::Leaders.states[role].should be_true
    ensure
      JoobQUI::Leaders.stop_all
      pool.del("joobqui:lease:#{role}")
    end
    JoobQUI::Leaders.leader?(role).should be_false
  end
end
