module JoobQUI
  # Redis-backed notification channel store (`joobqui:channels:records`) used when `DATABASE_URL` is omitted.
  # URLs and secrets are sealed with `Api::Notifications::SecretBox` bound to `"#{id}:url"` and `"#{id}:secret"`.
  class RedisChannelStore < Api::Notifications::ChannelStore
    SEQ_KEY  = "joobqui:channels:seq"
    HASH_KEY = "joobqui:channels:records"

    record StoredRecord,
      id : Int64,
      name : String,
      kind : String,
      enabled : Bool,
      min_severity : String,
      email : String?,
      url_sealed : String?,
      secret_sealed : String? do
      include JSON::Serializable
    end

    def initialize(@box : Api::Notifications::SecretBox = Api::Notifications::SecretBox.from_env,
                   @redis : -> ::Redis::PooledClient = -> { JoobQ::RedisStore.instance.redis })
    end

    def all : Array(Api::Notifications::Destination)
      records.sort_by(&.id).map { |rec| read(rec) }
    end

    def find(id : Int64) : Api::Notifications::Destination?
      raw = @redis.call.hget(HASH_KEY, id.to_s) || return
      read(StoredRecord.from_json(raw))
    rescue JSON::ParseException
      nil
    end

    def create(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      r = @redis.call
      if records.any? { |rec| rec.name.downcase == destination.name.downcase }
        raise Api::Conflict.new("A channel named #{destination.name.inspect} already exists")
      end

      id = r.incr(SEQ_KEY).to_i64
      stored = StoredRecord.new(
        id: id,
        name: destination.name,
        kind: destination.kind.wire,
        enabled: destination.enabled?,
        min_severity: destination.min_severity.to_s.underscore,
        email: destination.email,
        url_sealed: seal(destination.url, id, "url"),
        secret_sealed: seal(destination.secret, id, "secret")
      )
      r.hset(HASH_KEY, id.to_s, stored.to_json)
      destination.id = id
      destination
    end

    def update(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      id = destination.id || raise Api::NotFound.new("No such channel")
      r = @redis.call
      existing_raw = r.hget(HASH_KEY, id.to_s) || raise Api::NotFound.new("No such channel")
      existing = StoredRecord.from_json(existing_raw)

      if records.any? { |rec| rec.id != id && rec.name.downcase == destination.name.downcase }
        raise Api::Conflict.new("A channel named #{destination.name.inspect} already exists")
      end

      keep_url = destination.url.nil? && destination.lost.includes?("url")
      keep_secret = destination.secret.nil? && destination.lost.includes?("secret")

      url_sealed = keep_url ? existing.url_sealed : seal(destination.url, id, "url")
      secret_sealed = keep_secret ? existing.secret_sealed : seal(destination.secret, id, "secret")

      updated = StoredRecord.new(
        id: id,
        name: destination.name,
        kind: destination.kind.wire,
        enabled: destination.enabled?,
        min_severity: destination.min_severity.to_s.underscore,
        email: destination.email,
        url_sealed: url_sealed,
        secret_sealed: secret_sealed
      )
      r.hset(HASH_KEY, id.to_s, updated.to_json)
      destination
    end

    def delete(id : Int64) : Bool
      @redis.call.hdel(HASH_KEY, id.to_s) > 0
    end

    private def records : Array(StoredRecord)
      raw = @redis.call.hvals(HASH_KEY)
      list = Array(StoredRecord).new(raw.size)
      raw.each do |entry|
        list << StoredRecord.from_json(entry.to_s)
      rescue JSON::ParseException
      end
      list
    end

    private def seal(value : String?, id : Int64, column : String) : String?
      value.try { |text| @box.seal(text, "#{id}:#{column}") }
    end

    private def unseal(value : String?, id : Int64, column : String, lost : Array(String)) : String?
      value.try { |text| @box.open(text, "#{id}:#{column}") }
    rescue Api::Notifications::SecretBox::Unreadable
      Log.error { "Channel #{id}: its sealed #{column} cannot be opened with the current key (JOOBQUI_SECRETS_KEY changed?)" }
      lost << column
      nil
    end

    private def read(record : StoredRecord) : Api::Notifications::Destination
      id = record.id
      lost = [] of String
      Api::Notifications::Destination.new(
        record.name,
        Api::Notifications::Kind.from_wire?(record.kind) || Api::Notifications::Kind::Webhook,
        record.enabled,
        JoobQPro::Alerting::AlertSeverity.parse?(record.min_severity) || JoobQPro::Alerting::AlertSeverity::Info,
        record.email,
        unseal(record.url_sealed, id, "url", lost),
        unseal(record.secret_sealed, id, "secret", lost),
        id
      ).tap { |d| d.lost = lost }
    end
  end
end
