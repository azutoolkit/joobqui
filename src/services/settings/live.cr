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

    # Polls *version* every `POLL` and calls *reload* when it changed (also once at start). Returns the fiber's stop
    # switch. A reload that fails keeps the previous values and is tried again at the next change.
    def self.watch(version : -> String?, reload : -> Nil, every : Time::Span = POLL) : Atomic(Bool)
      stop = Atomic(Bool).new(false)
      seen = version.call rescue nil
      reload.call rescue nil
      spawn(name: "joobqui-settings-live") do
        until stop.get
          sleep every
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
      stop
    end
  end
end
