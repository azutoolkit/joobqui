module JoobQUI
  # Notification channels in the `notification_channels` table. The URL and the key of a channel are sealed
  # (`Api::Notifications::SecretBox`, bound to the channel's id and the column) before they are written, so the table
  # holds no credential in the clear.
  class PgChannelStore < Api::Notifications::ChannelStore
    def initialize(@box : Api::Notifications::SecretBox = Api::Notifications::SecretBox.from_env)
    end

    def all : Array(Api::Notifications::Destination)
      NotificationChannelRecord.order(:id).all.map { |record| read(record) }
    end

    def find(id : Int64) : Api::Notifications::Destination?
      NotificationChannelRecord.find(id).try { |record| read(record) }
    end

    # The row is made first, without credentials, because what is sealed is bound to the id the row gets; both steps
    # are one transaction, so a channel is never seen half made.
    def create(destination : Api::Notifications::Destination) : Api::Notifications::Destination
      now = Time.utc
      JOOBQ_DB.transaction do
        id = JOOBQ_DB.insert.into(:notification_channels).values(name: destination.name, kind: destination.kind.wire,
          enabled: destination.enabled?, min_severity: destination.min_severity.to_s.underscore,
          email: destination.email, created_at: now, updated_at: now).last_insert_id
        JOOBQ_DB.update.table(:notification_channels).set(url_sealed: seal(destination.url, id, "url"),
          secret_sealed: seal(destination.secret, id, "secret")).where(id: id).commit
        destination.id = id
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
      fields = {:name => destination.name, :enabled => destination.enabled?,
                :min_severity => destination.min_severity.to_s.underscore, :email => destination.email,
                :updated_at => Time.utc} of Symbol => DB::Any
      fields[:url_sealed] = seal(destination.url, id, "url") unless keep_url
      fields[:secret_sealed] = seal(destination.secret, id, "secret") unless keep_secret
      changed = JOOBQ_DB.update.table(:notification_channels).set(fields).where(id: id).commit.rows_affected
      raise Api::NotFound.new("No such channel") if changed.zero?

      destination
    rescue ex
      raise Api::Conflict.new("A channel named #{destination.name.inspect} already exists") if AccountService.unique_violation?(ex)

      raise ex
    end

    def delete(id : Int64) : Bool
      JOOBQ_DB.delete.from(:notification_channels).where(id: id).commit.rows_affected > 0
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

    private def read(record : NotificationChannelRecord) : Api::Notifications::Destination
      id, name, kind, enabled = record.id!, record.name, record.kind, record.enabled
      severity, email, url, secret = record.min_severity, record.email, record.url_sealed, record.secret_sealed
      lost = [] of String
      Api::Notifications::Destination.new(name, Api::Notifications::Kind.from_wire?(kind) || Api::Notifications::Kind::Webhook, enabled,
        JoobQPro::Alerting::AlertSeverity.parse?(severity) || JoobQPro::Alerting::AlertSeverity::Info, email, unseal(url, id, "url", lost), unseal(secret, id, "secret", lost), id).tap { |d| d.lost = lost }
    end
  end
end
