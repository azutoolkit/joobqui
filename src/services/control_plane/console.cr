require "./api"
require "uuid/json"
require "./browser_sessions"
require "./fleet_reader"

module JoobQUI::ControlPlane
  record OrganizationAccess, id : UUID, slug : String, name : String, role : String do
    include JSON::Serializable
  end

  abstract class OrganizationsReader
    abstract def list(account_id : Int64) : Array(OrganizationAccess)
  end

  class PostgresOrganizationsReader < OrganizationsReader
    def initialize(@db : DB::Database); end

    def list(account_id : Int64) : Array(OrganizationAccess)
      @db.query_all("SELECT o.id,o.slug,o.name,m.role FROM organizations o JOIN organization_memberships m ON m.organization_id=o.id WHERE m.account_id=$1 ORDER BY o.slug LIMIT 100", account_id) do |r|
        OrganizationAccess.new(r.read(UUID), r.read(String), r.read(String), r.read(String))
      end
    end
  end

  class ConsoleDirectory
    def initialize(@organizations : OrganizationsReader, @directory : T::Directory); end

    def organizations(principal : Principal) : String
      rows = @organizations.list(principal.account_id)
      rows = rows.select { |row| row.id == principal.organization_id } if principal.organization_locked
      {organizations: rows, organization_id: principal.organization_id.to_s, account_id: principal.account_id, role: principal.role.to_s.downcase, environment_id: principal.environment_id.try(&.to_s), organization_locked: principal.organization_locked, mfa_enrolling: principal.mfa_enrolling}.to_json
    end

    def environments(principal : Principal, offset : Int32 = 0) : Array(T::Environment)
      if id = principal.environment_id
        item = @directory.find(T::Scope.new(principal.organization_id, id))
        rows = item && offset == 0 ? [item] : [] of T::Environment
      else
        rows = @directory.page(principal.organization_id, 9, offset)
      end
      rows.select { |row| row.organization_id == principal.organization_id && (!principal.environment_id || row.id == principal.environment_id) }
    end

    def environment(principal : Principal, id : UUID) : T::Environment
      raise ApiFailure.new(404, "environment_not_found") if principal.environment_id && principal.environment_id != id
      row = @directory.find(T::Scope.new(principal.organization_id, id))
      raise ApiFailure.new(404, "environment_not_found") unless row && row.id == id && row.organization_id == principal.organization_id
      row
    end

    def self.present(row : T::Environment) : JSON::Any
      observation = {} of String => JSON::Any
      begin
        saved = JSON.parse(row.probe_summary)
        %w[level observed_at connected used_memory_bytes maxmemory_bytes maxmemory_policy].each { |key| observation[key] = saved[key] if saved[key]? }
        if reasons = saved["reasons"]?.try(&.as_a?)
          observation["reasons"] = JSON::Any.new(reasons.first(16).select { |reason| reason.as_s?.try { |s| /\A[a-z_]{1,80}\z/.matches?(s) } })
        end
      rescue
        observation.clear
      end
      JSON.parse({id: row.id.to_s, organization_id: row.organization_id.to_s, slug: row.slug, name: row.name, status: row.status, credential_revision: row.credential_revision, observation: observation}.to_json)
    end
  end

  class RedisFleetReader < FleetReader
    def initialize(@provider : StoreProvider); end

    def sample(environment : T::Environment) : JSON::Any
      lease = @provider.acquire(environment)
      lease.store.telemetry
    ensure
      lease.try(&.close)
    end
  end

  # One instance-wide semaphore bounds all requests together. A small revision-
  # scoped cache reduces repeated reads; old entries never cross tenant scopes.
  class FleetTelemetry
    record Entry, at : Time, instant : Time::Instant, values : JSON::Any?, error : String?
    @slots : ::Channel(Nil)
    @cache = {} of String => Entry
    @lock = Mutex.new

    def initialize(@reader : FleetReader, @limits : RateLimiter, concurrency : Int32 = 8)
      raise ArgumentError.new("Fleet concurrency must be 1..8") unless (1..8).includes?(concurrency)
      @slots = ::Channel(Nil).new(concurrency)
      concurrency.times { @slots.send(nil) }
    end

    private def sample(env : T::Environment, key : String, index : Int32, results : ::Channel(Tuple(Int32, Entry))) : Nil
      begin
        values = @reader.sample(env)
        entry = Entry.new(Time.utc, Time.instant, values, nil)
      rescue
        entry = Entry.new(Time.utc, Time.instant, nil, "telemetry_unavailable")
      ensure
        @slots.send(nil)
      end
      @lock.synchronize do
        @cache.delete(@cache.min_by { |_, value| value.instant }.first) if @cache.size >= 256 && !@cache.has_key?(key)
        @cache[key] = entry
      end
      results.send({index, entry})
    end

    def call(principal : Principal, environments : Array(T::Environment)) : String
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("fleet:#{principal.organization_id}", 30)
      unless environments.first(8).all? { |env| env.organization_id == principal.organization_id && (!principal.environment_id || principal.environment_id == env.id) }
        raise ApiFailure.new(404, "environment_not_found")
      end
      results = ::Channel(Tuple(Int32, Entry)).new(8)
      environments.first(8).each_with_index do |env, index|
        key = "#{principal.organization_id}:#{env.id}:#{env.credential_revision}"
        known = @lock.synchronize { @cache[key]? }
        if env.status == "disabled"
          results.send({index, Entry.new(Time.utc, Time.instant, nil, "environment_disabled")})
        elsif known && Time.instant - known.instant < 10.seconds
          results.send({index, known})
        else
          select
          when @slots.receive
            spawn sample(env, key, index, results)
          else
            results.send({index, Entry.new(Time.utc, Time.instant, nil, "fleet_capacity_exhausted")})
          end
        end
      end
      ordered = Array(Entry?).new(Math.min(environments.size, 8), nil)
      ordered.size.times do
        i, value = results.receive
        ordered[i] = value
      end
      rows = ordered.map_with_index do |entry, i|
        value = entry.not_nil!
        {environment: ConsoleDirectory.present(environments[i]), observed_at: value.at, counters: value.values, error: value.error}
      end
      {observed_at: Time.utc, environments: rows, partial_failure: rows.any? { |row| row[:error] != nil }}.to_json
    end
  end
end

require "../../endpoints/control_plane/console_endpoints"
