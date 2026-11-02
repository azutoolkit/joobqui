require "http"

module JoobQUI::Api::Pipeline
  # The API's copy of `Azu::App::Scope`. Azu reports a finished response (`on_response`) and an unmatched or refused call
  # from the scope an `App` opens around its handlers; the API runs below the process's handlers, outside any app, so it
  # opens one of its own, for its own configuration: the clock starts here, `Azu.current_config` is the API's while the
  # call runs, and the response is reported when it is done. (The copy leaves out the in-flight count that lets an app
  # wait for its requests when it stops.)
  class Scope
    include HTTP::Handler

    def initialize(@app : Azu::App, @config : Azu::Configuration)
    end

    def call(context : HTTP::Server::Context) : Nil
      context.azu_started_at = Time.instant
      context.azu_in_app_scope = true
      Azu.with_scope(@app, @config) do
        begin
          call_next(context)
        ensure
          @config.report_unmatched_and_response_for(context)
        end
      end
    end
  end

  # The route pattern each call matched, by request id, until its response is reported. Azu's response event carries the
  # pattern with the mount prefix, and nothing for a 405 (which the metrics label by the route it missed) or a call
  # refused before routing; the call state knows better, and the event has no way to reach it.
  module CallPatterns
    @@patterns = {} of String => String
    @@lock = Sync::Mutex.new

    def self.set(request_id : String, pattern : String) : Nil
      @@lock.synchronize { @@patterns[request_id] = pattern }
    end

    def self.take(request_id : String?) : String?
      return unless request_id

      @@lock.synchronize { @@patterns.delete(request_id) }
    end
  end
end
