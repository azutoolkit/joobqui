require "./licence_notices"
require "./pro_token"

module JoobQUI::Licensing
  # The two trial mails that are due by date: three days before the 14-day trial ends, and when it has ended. (The
  # mail at the start is sent when the key is minted, `Ledger#issue_account_pro_token`.) A trial server never checks
  # in, so the portal looks at its own records: `billing_accounts.pro_trial_issued_at`.
  #
  # An organization that has paid meanwhile gets neither. Each mail is claimed with an UPDATE before it is sent, so
  # several portal instances send it once; a mail that then fails to send is not retried (best effort, like every
  # licence notice). A trial that ended more than a week ago is left alone, so turning this on mails nobody about the past.
  class TrialNotices
    Log = ::Log.for("joobqui.licensing.trial_notices")

    REMIND_BEFORE = 3.days
    FORGET_AFTER  = 7.days
    # Paid: a subscription or a granted licence that is active. The trial's own licence is not.
    NOT_PAID = "NOT ((subscription_id IS NOT NULL OR manual_override) AND state='active' AND paid_until IS NOT NULL AND paid_until > $1)"

    @stop : ::Channel(Nil)? = nil

    def initialize(@db : DB::Database, @notices : LicenceNotices?)
    end

    # Sends what is due at *now*; returns how many organizations were mailed.
    def sweep(now : Time = Time.utc) : Int32
      notices = @notices || return 0
      lifetime = ProToken::TRIAL_LIFETIME.total_seconds
      sent = 0
      @db.query_all(
        "UPDATE billing_accounts SET pro_trial_reminded_at=$1 WHERE pro_trial_issued_at IS NOT NULL AND pro_trial_reminded_at IS NULL " \
        "AND pro_trial_issued_at + make_interval(secs => $2) > $1 AND pro_trial_issued_at + make_interval(secs => $3) <= $1 AND #{NOT_PAID} " \
        "RETURNING organization_id, pro_trial_issued_at",
        now, lifetime, lifetime - REMIND_BEFORE.total_seconds, as: {UUID, Time}).each do |org, issued|
        notices.notify(LicenceNotices::Notice.new("trial_ending", org, [{"Trial ends", TrialNotices.day(issued + ProToken::TRIAL_LIFETIME)}]))
        sent += 1
      end
      @db.query_all(
        "UPDATE billing_accounts SET pro_trial_ended_notified_at=$1 WHERE pro_trial_issued_at IS NOT NULL AND pro_trial_ended_notified_at IS NULL " \
        "AND pro_trial_issued_at + make_interval(secs => $2) <= $1 AND pro_trial_issued_at + make_interval(secs => $3) > $1 AND #{NOT_PAID} " \
        "RETURNING organization_id, pro_trial_issued_at",
        now, lifetime, lifetime + FORGET_AFTER.total_seconds, as: {UUID, Time}).each do |org, issued|
        notices.notify(LicenceNotices::Notice.new("trial_ended", org, [{"Trial ended", TrialNotices.day(issued + ProToken::TRIAL_LIFETIME)}]))
        sent += 1
      end
      sent
    end

    def self.day(time : Time) : String
      time.to_utc.to_s("%Y-%m-%d (UTC)")
    end

    # Sweeps now and then every *interval*, for the life of the process. A failure is logged as one line and tried
    # again at the next turn.
    def start(interval : Time::Span = 1.hour) : Nil
      return unless @notices
      stop = @stop = ::Channel(Nil).new(1)
      spawn(name: "joobqui-trial-notices") do
        loop do
          begin
            sweep
          rescue ex
            Log.warn { "trial_notices_failed (#{ex.class.name})" }
          end
          select
          when stop.receive?
            break
          when timeout(interval)
          end
        end
      end
    end

    # Ends the sweeps (a sweep in progress finishes its turn). Called when the portal shuts down.
    def stop : Nil
      @stop.try(&.close)
      @stop = nil
    end
  end
end
