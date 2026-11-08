require "log"
require "sync/mutex"

module JoobQUI::Settings
  # The settings that apply without a restart (`Apply::Live` in the catalogue). Code that reads one asks `Live.value`
  # instead of `ENV`: until the self-hosted web process starts the reloader that is `ENV` itself, afterwards the value
  # saved in the console (or the default) unless the operator's environment sets it, which always wins.
  #
  # Every instance polls the Redis key `joobqui:settings:version` (`VERSION_KEY`), which a save increments, and reloads
  # the saved values when it changed: a change reaches all web instances within `POLL` seconds.
  module Live
    VERSION_KEY = "joobqui:settings:version"
    POLL        = 2.seconds

    @@lock = Sync::Mutex.new
    @@values : Hash(String, String?)? = nil
    @@hooks = [] of Proc(Nil)

    # The value of a live setting: the operator's environment, else the saved one, else nil (the default applies).
    def self.value(name : String) : String?
      values = @@lock.synchronize { @@values }
      if values && values.has_key?(name)
        values[name]
      else
        ENV[name]?
      end
    end

    # Replaces the values of the live settings (every name the operator's environment does not set: nil means the
    # default) and runs the hooks that copy them where code reads them.
    def self.replace(values : Hash(String, String?)) : Nil
      @@lock.synchronize { @@values = values }
      hooks = @@lock.synchronize { @@hooks.dup }
      hooks.each(&.call)
    end

    # Called after every reload (and once when registered).
    def self.on_change(&hook : -> Nil) : Nil
      @@lock.synchronize { @@hooks << hook }
      hook.call
    end

    # Back to reading `ENV` (specs).
    def self.reset : Nil
      @@lock.synchronize do
        @@values = nil
        @@hooks.clear
      end
    end

    # The reloader's fiber: `stop` ends it at once (it waits on a channel, not a sleep), after a reload under way.
    class Watcher
      def initialize(@stop : ::Channel(Nil), @done : ::Channel(Nil))
      end

      def stop : Nil
        @stop.close
        @done.receive?
      end
    end

    # Polls *version* every `POLL` and calls *reload* when it changed (also once at start). Any other value counts as a
    # change, a smaller one too (Redis was flushed or replaced) and a vanished key. A reload that fails keeps the previous
    # values and is tried again at the next poll.
    def self.watch(version : -> String?, reload : -> Nil, every : Time::Span = POLL) : Watcher
      stop = ::Channel(Nil).new
      done = ::Channel(Nil).new
      seen = version.call rescue nil
      begin
        reload.call
      rescue
      end
      spawn(name: "joobqui-settings-live") do
        watch_loop(stop, version, reload, every, seen)
      ensure
        done.close
      end
      Watcher.new(stop, done)
    end

    private def self.watch_loop(stop : ::Channel(Nil), version : -> String?, reload : -> Nil, every : Time::Span, seen : String?) : Nil
      begin
        loop do
          select
          when stop.receive?
            break
          when timeout(every)
          end
          begin
            current = version.call
            if current != seen
              reload.call
              seen = current
            end
          rescue ex
            ::Log.for("joobqui.settings").warn { "Reloading the live settings failed (#{ex.class.name}); keeping the previous values" }
          end
        end
      end
    end
  end
end
