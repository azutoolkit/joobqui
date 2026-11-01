require "joobq_pro"

# A showcase workflow that outlasts its own time limit: reconciling takes longer than the run may take, so the
# engine asks it to stop because of the timeout, undoes the books it opened, and ends it timed out. The run
# cannot close while the reconcile activity is still in flight (it ignores the stop request on purpose), so the
# console shows "timing out" for several seconds: long enough to see. Undoing the books is slow too, so the
# "compensating" phase is visible as well.
module JoobQUI::Demo
  class OpenBooks
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
      sleep 100.milliseconds
      "opened"
    end
  end

  class ReopenBooks
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
      sleep 3.seconds
      "closed again"
    end
  end

  class ReconcileAccounts
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
      sleep 8.seconds
      "reconciled"
    end
  end

  {% for activity in %w[OpenBooks ReopenBooks ReconcileAccounts] %}
    JoobQPro::Workflows.register_activity JoobQUI::Demo::{{ activity.id }}
  {% end %}

  def self.ledger_close : JoobQPro::Workflows::Definition
    JoobQPro::Workflows::Definition.new("ledger-close", [
      JoobQPro::Workflows::Step.activity("open_books", "OpenBooks", compensate: JoobQPro::Workflows::Compensation.new("ReopenBooks")),
      JoobQPro::Workflows::Step.activity("reconcile_accounts", "ReconcileAccounts", ["open_books"]),
    ], timeout_ms: 2_000_i64).validate!
  end
end
