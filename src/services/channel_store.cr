module JoobQUI
  # Notification channels in the `notification_channels` table. The URL and the key of a channel are sealed
  # (`Api::Notifications::SecretBox`) before they are written, so the table holds no credential in the clear.
  class PgChannelStore < Api::Notifications::ChannelStore
    COLUMNS = "id, name, kind, enabled, min_severity, email, url_sealed, secret_sealed"

    def initialize(@box : Api::Notifications::SecretBox = Api::Notifications::SecretBox.from_env)
    end

    def all : Array(Api::Notifications::Destination)
      JOOBQ_DB.exec_query do |db|
        db.query_all("SELECT #{COLUMNS} FROM notification_channels ORDER BY id") { |rs| read(rs) }
      end
    end

    def find(id : Int64) : Api::Notifications::Destination?
      JOOBQ_DB.exec_query do |db|
        db.query_all("SELECT #{COLUMNS} FROM notification_channels WHERE id = $1", id) { |rs| read(rs) }.first?
      end
    end

    def create(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      now = Time.utc
      id = JOOBQ_DB.exec_query do |db|
        db.scalar("INSERT INTO notification_channels (name, kind, enabled, min_severity, email, url_sealed, secret_sealed, created_at, updated_at) " \
                  "VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $8) RETURNING id",
          destination.name, destination.kind.wire, destination.enabled?, destination.min_severity.to_s.underscore,
          destination.email, seal(destination.url), seal(destination.secret), now).as(Int64)
      end
      destination.id = id
      destination
    rescue ex
      raise Api::Conflict.new("A channel named #{destination.name.inspect} already exists") if AccountService.unique_violation?(ex)

      raise ex
    end

    def update(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      changed = JOOBQ_DB.exec_query do |db|
        db.exec("UPDATE notification_channels SET name = $2, enabled = $3, min_severity = $4, email = $5, url_sealed = $6, secret_sealed = $7, updated_at = $8 WHERE id = $1",
          destination.id, destination.name, destination.enabled?, destination.min_severity.to_s.underscore, destination.email,
          seal(destination.url), seal(destination.secret), Time.utc).rows_affected
      end
      raise Api::NotFound.new("No such channel") if changed.zero?

      destination
    rescue ex
      raise Api::Conflict.new("A channel named #{destination.name.inspect} already exists") if AccountService.unique_violation?(ex)

      raise ex
    end

    def delete(id : Int64) : Bool
      JOOBQ_DB.exec_query { |db| db.exec("DELETE FROM notification_channels WHERE id = $1", id).rows_affected > 0 }
    end

    private def seal(value : String?) : String?
      value.try { |text| @box.seal(text) }
    end

    # A value that cannot be opened (the key changed) reads as missing; the channel then fails to send, with a clear error,
    # until its URL and key are entered again.
    private def unseal(value : String?) : String?
      value.try { |text| @box.open(text) }
    rescue Api::Notifications::SecretBox::Unreadable
      Log.error { "A channel's sealed URL or key cannot be opened with the current key (JOOBQUI_SECRETS_KEY / SESSION_SECRET changed?)" }
      nil
    end

    private def read(rs : DB::ResultSet) : Api::Notifications::Destination
      id, name, kind, enabled, severity, email, url, secret = rs.read(Int64, String, String, Bool, String, String?, String?, String?)
      Api::Notifications::Destination.new(name, Api::Notifications::Kind.from_wire?(kind) || Api::Notifications::Kind::Webhook, enabled,
        JoobQPro::Alerting::AlertSeverity.parse?(severity) || JoobQPro::Alerting::AlertSeverity::Info, email, unseal(url), unseal(secret), id)
    end
  end
end
