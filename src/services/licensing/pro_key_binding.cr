require "log"
require "sync/mutex"
require "./pro_token"

module JoobQUI::Licensing
  # Decides which JoobQ Pro key a self-hosted process holds, and holds it. From JoobQ 0.9.0 nothing in this process
  # needs the key: JoobQ Pro is part of the `joobq` shard and has no licence check. The key is kept only to be passed
  # on, in the worker-join bundle (`Api::WorkerJoin::Bundle`), to `--worker` processes built before 0.9.0, whose
  # joobq-pro 0.8 refuses new Pro work without one. The portal still issues it at each licence check-in.
  #
  # A Pro key is held only for the licence it belongs to: issued to the licence's organization (`sub`), and a paid key
  # to the licence's own deployment (`dep`). One key pair signs every customer's keys, so without this check a server
  # could pass on another customer's key.
  #
  # Candidates, in order: a join bundle's key, then the paid key the deployment's check-in delivered (kept in Redis
  # under `DeploymentVerifier::PRO_REDIS_PREFIX`), then `JOOBQ_PRO_LICENSE`, then `JOOBQ_PRO_LICENSE_FILE`.
  module ProKeyBinding
    Log = ::Log.for("joobqui.pro_key")

    ENV_KEY  = "JOOBQ_PRO_LICENSE"
    ENV_FILE = "JOOBQ_PRO_LICENSE_FILE"
    # The most a key file is read (a key is far smaller).
    MAX_FILE_BYTES = ProToken::MAX_TOKEN_BYTES

    # What this process runs the binding on, as one value: whether it is enforced (every process of the self-hosted
    # binary, web and `--worker`, sets it at its start; other binaries, the control plane and specs, hold no key), for
    # a `--worker` that joined by token (`Bootstrap::Join`) the licence and the Pro key of its server's bundle, and the
    # key chosen last (`current`). The join fiber replaces it whole under the lock and readers take one snapshot, so a
    # refresh never pairs one bundle's licence with another's key.
    record State, enforced : Bool = false, joined : Bool = false, licence : Settings? = nil, bundled : String? = nil,
      current : String? = nil

    @@state = State.new
    @@lock = Sync::Mutex.new

    def self.state : State
      @@lock.synchronize { @@state }
    end

    private def self.update(& : State -> State) : Nil
      @@lock.synchronize { @@state = yield @@state }
    end

    def self.enforce! : Nil
      update(&.copy_with(enforced: true))
    end

    def self.enforced? : Bool
      state.enforced
    end

    # Specs only: turn enforcement off again after exercising it.
    def self.enforced=(value : Bool) : Nil
      update(&.copy_with(enforced: value))
    end

    # Why a verified token is not honoured for this licence, or nil when it is. Only a licence key whose signature
    # was checked names the organization and deployment to compare with: ids from the environment could be copied out
    # of any Pro key (its claims are readable), so they bind nothing.
    #
    # `expired_ok`: an expired key of this licence is still kept and passed on. joobq-pro 0.8 (a worker built before
    # 0.9.0) honours a paid key for 7 days past its expiry and after that refuses only new Pro work (runs in flight
    # finish, rate limits and uniqueness keep working). Whose key it is gets checked either way.
    def self.refusal(claims : ProToken::Claims, settings : Settings?, now : Time = Time.utc, expired_ok : Bool = false) : String?
      return "this process has no verified licence key" unless settings && settings.verified?
      return "it has expired" if claims.expired?(now) && !expired_ok
      return "it was issued to another organization" unless claims.subject == settings.organization_id.to_s
      if claims.type.paid?
        deployment = claims.deployment || return "it names no deployment"
        return "it was issued to another deployment" unless deployment == settings.client_id.to_s
      elsif bound = claims.deployment
        # A trial key the portal issued at a check-in names its server too. (One that names none is a key from before
        # trials were connected: it runs on any server of its organization until it expires.)
        return "it was issued to another deployment" unless bound == settings.client_id.to_s
      end
      nil
    end

    # A `--worker` that joined by token (`Bootstrap::Join`): the licence and the Pro key from its server's bundle. The
    # licence is verified here like any other (`Settings.from_claims`), and the bundle's key is the first candidate,
    # under the same `refusal` rules: a key of another organization or deployment is refused whoever sent it.
    def self.joined? : Bool
      state.joined
    end

    def self.bundled : String?
      state.bundled
    end

    # Records the bundle's licence (its JWT) and Pro key; with a licence that does not verify no key is held.
    #
    # The licence identifies whom a Pro key must belong to, as on the web process (whose `Settings.from_store` does not
    # look at the licence's expiry either).
    def self.join(licence : String?, pro : String?, public_keys : Hash(String, String) | String? = TrustedKeys.resolve) : Nil
      verified = licence.try do |jwt|
        begin
          Settings.from_claims(jwt, public_keys)
        rescue Failure
          Log.warn { "The licence the server sent cannot be verified; this worker holds no JoobQ Pro key." }
          nil
        end
      end
      bundled = pro.try(&.strip.presence)
      update { |state| State.new(enforced: true, joined: true, licence: verified, bundled: bundled, current: state.current) }
    end

    # Specs only.
    def self.leave : Nil
      update { State.new }
    end

    # The first acceptable key among the candidates, or nil. Logs one line for each key it skips (never the key).
    #
    # A key that is still valid always wins. With none, the first EXPIRED key of this licence is kept instead of no
    # key at all: joobq-pro 0.8 reads its expiry itself (7 days of grace for a paid key, then only new Pro work is
    # refused), so a lapse or a restart does not fail the work in flight on a worker built before 0.9.0. A key of
    # another organization or deployment, or one that does not verify, is never kept.
    def self.choose(settings : Settings?, delivered : String?, env = ENV, keys : Hash(String, Bytes) = trusted_keys,
                    now : Time = Time.utc, bundled : String? = state.bundled) : String?
      candidates = {
        {"the server's join bundle", bundled},
        {"the deployment's licence check-in", delivered},
        {ENV_KEY, env[ENV_KEY]?},
        {ENV_FILE, read_file(env[ENV_FILE]?)},
      }
      expired = nil
      candidates.each do |source, raw|
        token = raw.try(&.strip.presence) || next
        claims = ProToken.verify?(token, keys)
        reason = claims ? refusal(claims, settings, now) : "it is not a valid JoobQ Pro key"
        return token unless reason
        if claims && expired.nil? && refusal(claims, settings, now, expired_ok: true).nil?
          expired = {source, token}
        else
          Log.warn { "Ignoring the JoobQ Pro key from #{source}: #{reason}." }
        end
      end
      expired.try do |source, token|
        Log.warn { "The JoobQ Pro key from #{source} has expired and no valid key replaces it: keeping it for its grace and for work in flight." }
        token
      end
    end

    # The Pro verification keys, or none when an override (non-release builds only) cannot be read.
    def self.trusted_keys : Hash(String, Bytes)
      ProTrustedKeys.resolve
    rescue
      Log.warn { "JOOBQ_PRO_PUBLIC_KEYS cannot be read; no Pro key can be verified." }
      {} of String => Bytes
    end

    # Holds the chosen key (nil when there is none) for `current`.
    def self.install(token : String?) : Nil
      held = token.try(&.strip.presence)
      update(&.copy_with(current: held))
    end

    # The Pro key this process holds, or nil: what the worker-join bundle passes on.
    def self.current : String?
      state.current
    end

    # The paid key the web process stored for this deployment, or nil. Raises when Redis cannot be read, so a refresh
    # keeps the key it has rather than switching Pro off for a moment's outage.
    def self.delivered(settings : Settings?, joined : Bool = joined?) : String?
      return nil if joined # its key comes in the bundle
      return nil unless settings && settings.verified?
      JoobQ::RedisStore.instance.redis.get("#{DeploymentVerifier::PRO_REDIS_PREFIX}#{settings.client_id}")
    end

    # Chooses and holds this process's Pro key. A no-op unless enforced. At start (`apply!`) a licence or Redis
    # that cannot be read means no key; `refresh` keeps the current key on such errors instead.
    def self.apply! : Nil
      snapshot = state
      apply!(current_settings(snapshot), snapshot)
    end

    def self.apply!(settings : Settings?, snapshot : State = state) : Nil
      return unless snapshot.enforced
      delivered = begin
        delivered(settings, snapshot.joined)
      rescue
        nil
      end
      install(choose(settings, delivered, bundled: snapshot.bundled))
    end

    # The licence this process runs under (the bundle's for a worker that joined by token, else the key saved when the
    # server signed in with JoobQ), or nil.
    def self.current_settings(snapshot : State = state) : Settings?
      return snapshot.licence if snapshot.joined
      Settings.from_store
    rescue
      nil
    end

    # How long a `--worker` process waits before it looks for its key again: soon while it has none (the web process
    # may not have checked in yet), rarely once it has one.
    WAITING_FOR_KEY = 1.minute
    HOLDING_KEY     = 15.minutes

    def self.refresh_interval(has_key : Bool) : Time::Span
      has_key ? HOLDING_KEY : WAITING_FOR_KEY
    end

    # Re-applies in the background (a `--worker` process): it picks up its first key within a minute of the web
    # process's first check-in, and follows renewals and revocations.
    def self.refresh : Nil
      return unless enforced?
      spawn(name: "joobqui-pro-key-refresh") do
        loop do
          sleep refresh_interval(!current.nil?)
          begin
            snapshot = state
            settings = current_settings(snapshot)
            install(choose(settings, delivered(settings, snapshot.joined), bundled: snapshot.bundled))
          rescue ex
            Log.warn { "Could not refresh the JoobQ Pro key (#{ex.class.name}); keeping the current one." }
          end
        end
      end
    end

    private def self.read_file(path : String?) : String?
      path = path.try(&.strip.presence) || return nil
      File.open(path) { |file| String.build { |io| IO.copy(file, io, MAX_FILE_BYTES + 1) } }
    rescue File::Error | IO::Error
      Log.warn { "#{ENV_FILE} cannot be read." }
      nil
    end
  end
end
