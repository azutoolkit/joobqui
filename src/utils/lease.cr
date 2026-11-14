module JoobQUI
  # A lock in Redis that expires by itself: whoever holds it does a job that only one instance of the console should
  # do. The value is a random token, so only the holder can extend or give up the lock, never an instance whose
  # lease has already run out and passed to another.
  class Lease
    RENEW = <<-LUA
      if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('PEXPIRE', KEYS[1], ARGV[2]) end
      return 0
      LUA

    RELEASE = <<-LUA
      if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('DEL', KEYS[1]) end
      return 0
      LUA

    getter name : String
    getter ttl : Time::Span
    getter owner : String
    getter key : String

    def initialize(@redis : ::Redis::PooledClient, @name : String, @ttl : Time::Span, @owner : String = Random::Secure.hex(16), key : String? = nil)
      raise ArgumentError.new("A lease needs a name") if @name.blank?
      raise ArgumentError.new("A lease ttl must be at least a millisecond") if @ttl.total_milliseconds < 1
      @key = key || "joobqui:lease:#{@name}"
    end

    # Takes the lease if nobody holds it. False when someone else does (or this owner already does: renew it).
    # Raises `Redis::Error` when Redis cannot answer.
    def acquire : Bool
      @redis.set(key, @owner, px: ttl_ms, nx: true) == "OK"
    end

    # Extends the lease for another ttl, if this owner still holds it.
    def renew : Bool
      @redis.eval(RENEW, [key], [@owner, ttl_ms.to_s]) == 1
    end

    # Gives the lease up, if this owner still holds it, so that another instance need not wait for the ttl.
    def release : Bool
      @redis.eval(RELEASE, [key], [@owner]) == 1
    end

    # Whether the key currently holds this owner's token (for specs and diagnostics; a lease can be lost a moment later).
    def held? : Bool
      @redis.get(key) == @owner
    end

    private def ttl_ms : Int64
      @ttl.total_milliseconds.to_i64
    end
  end

  # Keeps a lease renewed from a fiber and says whether this process is the leader right now.
  #
  # Fail-safe: leadership is only claimed until `ttl` after the *start* of the last successful acquire or renew, and a
  # failed renew (Redis down, a timeout) does not extend it. A process that loses Redis therefore stops acting as leader
  # no later than the moment the lease can have passed to someone else; an answer that arrives late does not stretch it.
  # A renew that finds another owner ends leadership at once.
  class Leader
    Log = ::Log.for("joobqui.leader")

    getter role : String
    @valid_until : Time::Instant?

    # `renew_every` defaults to a third of the ttl, so that two renewals can fail before leadership is lost. A `sleeper`
    # (specs) waits for the span, or for the channel it is given to close, whichever comes first.
    def initialize(@lease : Lease, role : String? = nil, renew_every : Time::Span? = nil,
                   @clock : -> Time::Instant = -> { Time.instant }, @sleeper : (Time::Span, ::Channel(Nil) -> Nil)? = nil)
      @role = role || @lease.name
      @renew_every = renew_every || @lease.ttl / 3
      @lock = Sync::Mutex.new
      @valid_until = nil
      @stop = ::Channel(Nil).new
      @done = ::Channel(Nil).new
      @running = false
      @stopped = false
      @announced = false
    end

    # The lease's owner token (what the lease key holds while this process leads).
    def owner : String
      @lease.owner
    end

    def leader? : Bool
      @lock.synchronize { !!@valid_until.try { |limit| @clock.call < limit } }
    end

    # One round: renew if this process holds the lease, else try to take it. Public so that specs (and a caller that
    # wants to decide now) can drive it with their own clock. Never raises.
    def tick : Bool
      began = @clock.call
      held = @lease.renew || @lease.acquire
      @lock.synchronize { @valid_until = held ? began + @lease.ttl : nil }
      Log.info { "#{@role}: this instance is now the leader" } if held && !@announced
      Log.info { "#{@role}: this instance is no longer the leader" } if !held && @announced
      @announced = held
      held
    rescue ex
      # Redis could not answer: keep the leadership that is still within its ttl, claim nothing new.
      Log.warn { "#{@role}: could not reach Redis for the lease (#{ex.class})" }
      leader?
    end

    # Starts the fiber that calls `tick` every `renew_every` until `stop`.
    def start : self
      @lock.synchronize do
        return self if @running || @stopped

        @running = true
      end
      tick # decide now, so that a caller that asks right after starting gets an answer
      spawn(name: "leader-#{@role}") { run }
      self
    end

    # Ends the fiber, waits for it, and gives the lease up so another instance can take over at once.
    def stop : Nil
      running = @lock.synchronize do
        @stopped = true
        @valid_until = nil
        @running.tap { @running = false }
      end
      if running
        @stop.close
        @done.receive?
      end
      begin
        @lease.release
      rescue ex
        Log.warn { "#{@role}: could not release the lease (#{ex.class}); it expires by itself" }
      end
    end

    private def run : Nil
      loop do
        pause
        break if @stop.closed?

        tick
      end
    ensure
      @done.close
    end

    private def pause : Nil
      if sleeper = @sleeper
        sleeper.call(@renew_every, @stop)
      else
        select
        when @stop.receive?
        when timeout(@renew_every)
        end
      end
    end
  end

  # The leaders of this process by role, so that `/metrics` can report them and the code that needs one can ask for it
  # by name.
  module Leaders
    LOCK    = Sync::Mutex.new
    ROLES   = {} of String => Leader
    DEFAULT = 30.seconds

    # Starts (once) the leader for `role`. The lease key is `joobqui:lease:<role>`.
    def self.start(role : String, redis : ::Redis::PooledClient, ttl : Time::Span = DEFAULT) : Leader
      # Created under the lock, started outside it: starting asks Redis, and the lock must not be held across that.
      leader, fresh = LOCK.synchronize do
        known = ROLES[role]?
        known ? {known, false} : {(ROLES[role] = Leader.new(Lease.new(redis, role, ttl))), true}
      end
      leader.start if fresh
      leader
    end

    def self.get?(role : String) : Leader?
      LOCK.synchronize { ROLES[role]? }
    end

    # True when this process leads `role`; false when it does not, or when no leader for the role was started.
    def self.leader?(role : String) : Bool
      get?(role).try(&.leader?) || false
    end

    def self.states : Hash(String, Bool)
      LOCK.synchronize { ROLES.dup }.transform_values(&.leader?)
    end

    # Stops every leader (shutdown and specs).
    def self.stop_all : Nil
      stopping = LOCK.synchronize { ROLES.values.tap { ROLES.clear } }
      stopping.each(&.stop)
    end
  end
end
