module JoobQUI
  # Notification channels in the `notification_channels` table. The URL and the key of a channel are sealed
  # (`Api::Notifications::SecretBox`, bound to the channel's id and the column) before they are written, so the table
  # holds no credential in the clear.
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

    # The row is made first, without credentials, because what is sealed is bound to the id the row gets; both steps
    # are one transaction, so a channel is never seen half made.
    def create(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      now = Time.utc
      destination.id = JOOBQ_DB.exec_query do |db|
        db.transaction do |tx|
          connection = tx.connection
          id = connection.scalar("INSERT INTO notification_channels (name, kind, enabled, min_severity, email, created_at, updated_at) " \
                                 "VALUES ($1, $2, $3, $4, $5, $6, $6) RETURNING id",
            destination.name, destination.kind.wire, destination.enabled?, destination.min_severity.to_s.underscore, destination.email, now).as(Int64)
          connection.exec("UPDATE notification_channels SET url_sealed = $2, secret_sealed = $3 WHERE id = $1", id,
            seal(destination.url, id, "url"), seal(destination.secret, id, "secret"))
          id
        end
      end
      destination
    rescue ex
      raise Api::Conflict.new("A channel named #{destination.name.inspect} already exists") if AccountService.unique_violation?(ex)

      raise ex
    end

    # Everything is written sealed under the current scheme, which also brings an older channel up to date.
    def update(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      id = destination.id || raise Api::NotFound.new("No such channel")
      keep_url = destination.url.nil? && destination.lost.includes?("url")
      keep_secret = destination.secret.nil? && destination.lost.includes?("secret")
      changed = JOOBQ_DB.exec_query do |db|
        db.exec("UPDATE notification_channels SET name = $2, enabled = $3, min_severity = $4, email = $5, " \
                "url_sealed = CASE WHEN $9 THEN url_sealed ELSE $6 END, secret_sealed = CASE WHEN $10 THEN secret_sealed ELSE $7 END, updated_at = $8 WHERE id = $1",
          id, destination.name, destination.enabled?, destination.min_severity.to_s.underscore, destination.email,
          seal(destination.url, id, "url"), seal(destination.secret, id, "secret"), Time.utc, keep_url, keep_secret).rows_affected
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

    private def seal(value : String?, id : Int64, column : String) : String?
      value.try { |text| @box.seal(text, "#{id}:#{column}") }
    end

    # A value that cannot be opened (the key changed) reads as missing; the channel then fails to send, with a clear error,
    # until its URL and key are entered again.
    private def unseal(value : String?, id : Int64, column : String, lost : Array(String)) : String?
      value.try { |text| @box.open(text, "#{id}:#{column}") }
    rescue Api::Notifications::SecretBox::Unreadable
      Log.error { "Channel #{id}: its sealed #{column} cannot be opened with the current key (JOOBQUI_SECRETS_KEY changed?)" }
      lost << column
      nil
    end

    private def read(rs : DB::ResultSet) : Api::Notifications::Destination
      id, name, kind, enabled, severity, email, url, secret = rs.read(Int64, String, String, Bool, String, String?, String?, String?)
      lost = [] of String
      Api::Notifications::Destination.new(name, Api::Notifications::Kind.from_wire?(kind) || Api::Notifications::Kind::Webhook, enabled,
        JoobQPro::Alerting::AlertSeverity.parse?(severity) || JoobQPro::Alerting::AlertSeverity::Info, email, unseal(url, id, "url", lost), unseal(secret, id, "secret", lost), id).tap { |d| d.lost = lost }
    end
  end
end
