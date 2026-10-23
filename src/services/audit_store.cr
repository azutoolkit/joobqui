module JoobQUI
  # The audit log in the database: `audit_events`, which this class only ever adds to (and trims by age).
  class AuditStore < Api::AuditLog
    # Retention in days (`JOOBQUI_AUDIT_RETENTION_DAYS`, default 365); anything that is not a whole number of days
    # from 1 up is a typo, and a typo must not make the log disappear or grow forever unnoticed.
    DEFAULT_RETENTION_DAYS = 365

    def self.retention(value : String? = ENV["JOOBQUI_AUDIT_RETENTION_DAYS"]?) : Time::Span
      text = value.try(&.strip)
      return DEFAULT_RETENTION_DAYS.days if text.nil? || text.empty?

      days = text.to_i?
      return days.days if days && days >= 1

      LOG.warn { "JOOBQUI_AUDIT_RETENTION_DAYS=#{text.inspect} is not a whole number of days from 1; keeping #{DEFAULT_RETENTION_DAYS}" }
      DEFAULT_RETENTION_DAYS.days
    end

    def write(event : Api::AuditEvent) : Nil
      JOOBQ_DB.exec_query do |db|
        db.exec("INSERT INTO audit_events (occurred_at, actor, role, client, action, target, detail, outcome, request_id) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)",
          Time.unix_ms(event.at).to_utc, cut(event.actor, 255), cut(event.role, 20), cut(event.client, 64), cut(event.action, 100),
          cut(event.target, 500), event.detail.try { |text| cut(text, 255) }, cut(event.outcome, 20), cut(event.request_id, 64))
      end
    end

    def search(filter : Api::AuditFilter, offset : Int32, limit : Int32) : Array(Api::AuditEvent)
      conditions = [] of String
      args = [] of DB::Any
      add = ->(sql : String, value : DB::Any) { args << value; conditions << sql.sub("?", "$#{args.size}") }
      filter.actor.try { |text| add.call("actor ILIKE ?", "%#{escape(text)}%") }
      filter.action.try { |text| add.call("action ILIKE ?", "%#{escape(text)}%") }
      filter.outcome.try { |text| add.call("outcome = ?", text) }
      filter.from.try { |ms| add.call("occurred_at >= ?", Time.unix_ms(ms).to_utc) }
      filter.to.try { |ms| add.call("occurred_at <= ?", Time.unix_ms(ms).to_utc) }
      where = conditions.empty? ? "" : "WHERE #{conditions.join(" AND ")}"
      args << limit.to_i64
      args << offset.to_i64

      events = [] of Api::AuditEvent
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT id, occurred_at, actor, role, client, action, target, detail, outcome, request_id FROM audit_events #{where} " \
                      "ORDER BY id DESC LIMIT $#{args.size - 1} OFFSET $#{args.size}", args: args) do |rs|
          events << Api::AuditEvent.new(rs.read(Int64), rs.read(Time).to_unix_ms, rs.read(String), rs.read(String), rs.read(String),
            rs.read(String), rs.read(String), rs.read(String?), rs.read(String), rs.read(String))
        end
      end
      events
    end

    def purge(before : Time) : Int64
      JOOBQ_DB.exec_query { |db| db.exec("DELETE FROM audit_events WHERE occurred_at < $1", before.to_utc).rows_affected }
    end

    # A typed `%` or `_` means itself in a filter.
    private def escape(text : String) : String
      text.gsub(/[\\%_]/) { |char| "\\#{char}" }
    end

    private def cut(text : String, size : Int32) : String
      text.size > size ? text[0, size] : text
    end
  end
end
