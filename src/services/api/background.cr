require "sync/mutex"
require "log"

module JoobQUI::Api
  # Work that happens after the response has gone: it must not fail the request, and a failure is logged, never
  # shown to the caller. At most `MAX` pieces run at once; when that many are in flight (a slow mail server, a flood),
  # further work is dropped and the drop logged, so a stuck dependency cannot pile up fibers without end.
  module Background
    MAX = 20
    # The API's own log source, so the control plane can use this without loading the API's handler.
    LOG = ::Log.for("joobqui.api")

    # Specs run it in place (`Background.inline = true`) to see its effects.
    class_property inline : Bool = false

    @@running = 0
    @@lock = Sync::Mutex.new

    def self.run(what : String, &work : ->) : Nil
      if inline
        attempt(what, work)
        return
      end

      admitted = @@lock.synchronize { @@running < MAX ? (@@running += 1; true) : false }
      unless admitted
        LOG.warn { "Dropped the background #{what}: #{MAX} are already running" }
        return
      end

      spawn(name: what) do
        attempt(what, work)
      ensure
        @@lock.synchronize { @@running -= 1 }
      end
    end

    private def self.attempt(what : String, work : ->) : Nil
      work.call
    rescue ex
      LOG.error(exception: ex) { "Background #{what} failed" }
    end
  end
end
