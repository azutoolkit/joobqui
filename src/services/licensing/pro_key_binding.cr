require "log"
require "sync/mutex"
require "./pro_token"

module JoobQUI::Licensing
  # Decides which JoobQ Pro key a self-hosted process runs on. A Pro key is honoured only for the licence it belongs
  # to: issued to the licence's organization (`sub`), and a paid key to the licence's own deployment (`dep`). One key
  # pair signs every customer's keys, so without this check any valid key (another customer's) would unlock Pro.
  #
  # Candidates, in order: the paid key the deployment's check-in delivered (kept in Redis under
  # `DeploymentVerifier::PRO_REDIS_PREFIX`), then `JOOBQ_PRO_LICENSE`, then `JOOBQ_PRO_LICENSE_FILE`. The chosen one is
  # handed to joobq-pro as its explicit key (`JoobQPro::Licensing.key=`), which takes precedence over the environment
  # and the file; when none is acceptable the explicit key is empty, which joobq-pro reads as "no key". So joobq-pro
  # never picks up a key by itself in a self-hosted process.
  module ProKeyBinding
    Log = ::Log.for("joobqui.pro_key")

    ENV_KEY  = "JOOBQ_PRO_LICENSE"
    ENV_FILE = "JOOBQ_PRO_LICENSE_FILE"
    # The most a key file is read (a key is far smaller).
    MAX_FILE_BYTES = ProToken::MAX_TOKEN_BYTES

    # What this process runs the binding on, as one value: whether it is enforced (every process of the self-hosted
    # binary, web and `--worker`, sets it at its start, before anything builds a Pro object; other binaries, the control
    # plane and specs, leave joobq-pro as it is), and for a `--worker` that joined by token (`Bootstrap::Join`) the
    # licence and the Pro key of its server's bundle. The join fiber replaces it whole under the lock and readers take
    # one snapshot, so a refresh never pairs one bundle's licence with another's key.
    record State, enforced : Bool = false, joined : Bool = false, licence : Settings? = nil, bundled : String? = nil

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
    # `expired_ok`: an expired key of this licence is still handed to joobq-pro, which honours a paid key for 7 days
    # past its expiry and after that refuses only new Pro work (runs in flight finish, rate limits and uniqueness keep
    # working). Whose key it is gets checked either way.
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

    # Records the bundle's licence (its JWT) and Pro key; a licence that does not verify means no Pro (Core runs). A
    # worker that joined by token always runs on the binding, whatever the build: its key comes from the network.
    #
    # The licence identifies whom a Pro key must belong to, as on the web process (whose `Settings.from_store` does not
    # look at the licence's expiry either): whether Pro runs is the Pro key's own expiry, which the server stops renewing
    # once the licence lapses (after `DeploymentVerifier::GRACE_WINDOW` without a check-in).
    def self.join(licence : String?, pro : String?, public_keys : Hash(String, String) | String? = TrustedKeys.resolve) : Nil
      verified = licence.try do |jwt|
        begin
          Settings.from_claims(jwt, public_keys)
        rescue Failure
          Log.warn { "The licence the server sent cannot be verified; JoobQ Pro stays off on this worker." }
          nil
        end
      end
      bundled = pro.try(&.strip.presence)
      update { State.new(enforced: true, joined: true, licence: verified, bundled: bundled) }
    end

    # Specs only.
    def self.leave : Nil
      update { State.new }
    end

    # The first acceptable key among the candidates, or nil. Logs one line for each key it skips (never the key).
    #
    # A key that is still valid always wins. With none, the first EXPIRED key of this licence is kept instead of no
    # key at all: joobq-pro reads its expiry itself (7 days of grace for a paid key, then only new Pro work is
    # refused), so a lapse or a restart does not fail the work in flight. A key of another organization or
    # deployment, or one that does not verify, is never kept.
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

    # Development, test and CI builds only (`TrustedKeys::OVERRIDE_ALLOWED`: never a release build, which ignores the
    # variable): when `JOOBQ_PRO_PUBLIC_KEYS` is set, joobq-pro verifies Pro keys against those keys too, as this
    # binary already does. Without it a key signed by a local portal (`script/dev-console`) passes the checks here and
    # is then refused by joobq-pro, which knows only its embedded keys. joobq-pro itself refuses the replacement in
    # production. Returns whether the keys were handed over.
    def self.trust_override!(env = ENV, override_allowed : Bool = TrustedKeys::OVERRIDE_ALLOWED,
                             install : Hash(String, Bytes) -> Nil = ->(keys : Hash(String, Bytes)) { JoobQPro::Licensing.trusted_keys = keys }) : Bool
      return false unless override_allowed && env["JOOBQ_PRO_PUBLIC_KEYS"]?.try(&.strip.presence)
      install.call(ProTrustedKeys.resolve(env, override_allowed))
      Log.warn { "JoobQ Pro keys are verified against JOOBQ_PRO_PUBLIC_KEYS, not the embedded keys (a development build)." }
      true
    rescue ex : ProToken::Error | JoobQPro::LicenseError
      Log.warn { "JOOBQ_PRO_PUBLIC_KEYS is not used: #{ex.message}." }
      false
    end

    # Hands joobq-pro the key to run on (an empty explicit key when there is none).
    def self.install(token : String?) : Nil
      JoobQPro::Licensing.key = token || ""
    end

    # The paid key the web process stored for this deployment, or nil. Raises when Redis cannot be read, so a refresh
    # keeps the key it has rather than switching Pro off for a moment's outage.
    def self.delivered(settings : Settings?, joined : Bool = joined?) : String?
      return nil if joined # its key comes in the bundle
      return nil unless settings && settings.verified?
      JoobQ::RedisStore.instance.redis.get("#{DeploymentVerifier::PRO_REDIS_PREFIX}#{settings.client_id}")
    end

    # Chooses and installs this process's Pro key. A no-op unless enforced. At start (`apply!`) a licence or Redis
    # that cannot be read means no Pro; `refresh` keeps the current key on such errors instead.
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
    # process's first check-in, follows renewals and revocations, and its own key's expiry. The worker's Pro features
    # read the key per job (`Pro::LicensedMetrics`, joobq-pro's call-time checks), so no restart is needed.
    def self.refresh : Nil
      return unless enforced?
      spawn(name: "joobqui-pro-key-refresh") do
        loop do
          sleep refresh_interval(!JoobQPro::Licensing.key.to_s.empty?)
          begin
            snapshot = state
            settings = current_settings(snapshot)
            install(choose(settings, delivered(settings, snapshot.joined), bundled: snapshot.bundled))
          rescue ex
            Log.warn { "Could not refresh the JoobQ Pro key (#{ex.class.name}); keeping the current one." }
          end
          begin
            JoobQUI::Pro.start_metrics # a first key: start the metrics collector and alert evaluator now
          rescue ex
            Log.warn { "Could not start the JoobQ Pro metrics (#{ex.class.name})." }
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
