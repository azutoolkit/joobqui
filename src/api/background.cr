module JoobQUI::Api
  # Work that happens after the response has gone: it must not fail the request, and a failure is logged, never
  # shown to the caller.
  module Background
    # Specs run it in place (`Background.inline = true`) to see its effects.
    class_property inline : Bool = false

    def self.run(what : String, &work : ->) : Nil
      if inline
        attempt(what, work)
      else
        spawn(name: what) { attempt(what, work) }
      end
    end

    private def self.attempt(what : String, work : ->) : Nil
      work.call
    rescue ex
      Handler::Log.error(exception: ex) { "Background #{what} failed" }
    end
  end
end
