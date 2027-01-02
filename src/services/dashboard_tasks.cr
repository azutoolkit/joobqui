module JoobQUI
  # What a listed person may run on the running server from Azu's remote dashboard in edit mode (`azu connect joobqui --edit`, off
  # unless `REMOTE_DASHBOARD_EDIT` has `tasks`). Azu audits each through `DashboardSessions`.
  module DashboardTasks
    def self.define(tasks : Azu::AppTasks, retention : Api::Retention) : Nil
      tasks.define("retention:run", "One pass over the dead letters older than JOOBQUI_DLQ_RETENTION_DAYS, which it deletes, as the server does by itself every so often", remote: true) do |task|
        task.puts report(retention.settings.dead_letters_after, retention)
      end
    end

    private def self.report(keep : Time::Span?, retention : Api::Retention) : String
      return "JOOBQUI_DLQ_RETENTION_DAYS is not set: dead letters are kept." unless keep

      removed = retention.run_once
      removed ? "Deleted #{removed} dead letters older than #{keep.total_days.to_i} days. Run it again if more are due: a pass has a limit." : "A pass is going on right now."
    end
  end
end
