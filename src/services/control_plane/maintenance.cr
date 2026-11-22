module JoobQUI::ControlPlane
  # Bounded retention work, elected across replicas with a transaction lock.
  class Maintenance
    @stop = ::Channel(Nil).new(1)
    @done = ::Channel(Nil).new(1)

    def initialize(@db : DB::Database, @idle_sweep : Proc(Nil) = -> { nil }); end

    def sweep : Nil
      @db.transaction do |tx|
        c = tx.connection
        c.exec("SET LOCAL statement_timeout = '5s'")
        next unless c.query_one("SELECT pg_try_advisory_xact_lock($1)", 7_426_121_002_i64, as: Bool)
        %w[authly_tokens authly_states].each do |table|
          c.exec("DELETE FROM #{table} WHERE key_hash IN (SELECT key_hash FROM #{table} WHERE expires_at<now() ORDER BY expires_at LIMIT 500)")
        end
        c.exec("DELETE FROM licensed_oauth_codes WHERE code_hash IN (SELECT code_hash FROM licensed_oauth_codes WHERE expires_at<now() ORDER BY expires_at LIMIT 500)")
        c.exec("DELETE FROM licensed_access_tokens WHERE token_hash IN (SELECT token_hash FROM licensed_access_tokens WHERE expires_at<now() ORDER BY expires_at LIMIT 500)")
        c.exec("DELETE FROM billing_events WHERE event_id IN (SELECT event_id FROM billing_events WHERE created_at<now()-interval '90 days' ORDER BY created_at LIMIT 500)")
        c.exec("DELETE FROM pro_usage_reports WHERE id IN (SELECT id FROM pro_usage_reports WHERE reported_at<now()-interval '90 days' ORDER BY reported_at LIMIT 500)")
        c.exec("DELETE FROM control_browser_sessions WHERE token_hash IN (SELECT token_hash FROM control_browser_sessions WHERE expires_at < now() ORDER BY expires_at LIMIT 500)")
        c.exec("DELETE FROM control_sessions WHERE token_hash IN (SELECT token_hash FROM control_sessions WHERE expires_at < now() ORDER BY expires_at LIMIT 500)")
        c.exec("DELETE FROM idempotency_keys WHERE id IN (SELECT id FROM idempotency_keys WHERE expires_at < now() ORDER BY expires_at LIMIT 500 FOR UPDATE SKIP LOCKED)")
        c.exec("DELETE FROM control_rate_limits WHERE bucket IN (SELECT bucket FROM control_rate_limits WHERE starts_at < now()-interval '1 day' ORDER BY starts_at LIMIT 500)")
      end
    end

    def start : Nil
      spawn do
        loop do
          select
          when @stop.receive
            break
          when timeout(1.minute)
            begin
              @idle_sweep.call
              sweep
            rescue ex
              STDERR.puts({event: "maintenance_failed", error_type: ex.class.name}.to_json)
            end
          end
        end
      ensure
        @done.send(nil)
      end
    end

    def stop : Nil
      @stop.send(nil)
      @done.receive
    end
  end
end
