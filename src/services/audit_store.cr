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
      AuditEventRecord.insert_all([{
        occurred_at: Time.unix_ms(event.at).to_utc, actor: cut(event.actor, 255), role: cut(event.role, 20),
        client: cut(event.client, 64), action: cut(event.action, 100), target: cut(event.target, 500),
        detail: event.detail.try { |text| cut(text, 255) }, outcome: cut(event.outcome, 20), request_id: cut(event.request_id, 64),
      }])
    end

    def search(filter : Api::AuditFilter, offset : Int32, limit : Int32) : Array(Api::AuditEvent)
      query = AuditEventRecord.query
      filter.actor.try { |text| query = query.where { |row| row.actor.ilike("%#{escape(text)}%") } }
      filter.action.try { |text| query = query.where { |row| row.action.ilike("%#{escape(text)}%") } }
      filter.outcome.try { |text| query = query.where(outcome: text) }
      filter.from.try { |ms| query = query.where { |row| row.occurred_at >= Time.unix_ms(ms).to_utc } }
      filter.to.try { |ms| query = query.where { |row| row.occurred_at <= Time.unix_ms(ms).to_utc } }
      query.order(id: :desc).limit(limit).offset(offset).all.map(&.to_api)
    end

    # The events with an id above `cursor`, oldest first, at most `limit` (a range scan of the primary key; a
    # negative limit reads nothing).
    def after(cursor : Int64, limit : Int32) : Array(Api::AuditEvent)
      return [] of Api::AuditEvent if limit <= 0

      AuditEventRecord.query.where { |row| row.id > cursor }.order(id: :asc).limit(limit).all.map(&.to_api)
    end

    # The greatest id kept, 0 when there is none.
    def newest_id : Int64
      AuditEventRecord.query.order(id: :desc).limit(1).all.first?.try(&.id!) || 0_i64
    end

    def purge(before : Time) : Int64
      AuditEventRecord.delete_where { |row| row.occurred_at < before.to_utc }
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
