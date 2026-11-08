require "sync/mutex"
require "./catalog"

module JoobQUI::Settings
  # One row of the `settings` table as it is stored: a secret's value is sealed (`Sealer`, bound to "setting:<name>").
  record Row, name : String, value : String, updated_at : Time, updated_by : String

  # A saved value as the console shows it: the plain value (a secret's too, never sent out), when and by whom.
  record Saved, value : String, updated_at : Time, updated_by : String

  # Seals and opens secret values (the server's `JOOBQUI_SECRETS_KEY`, as for channels and second factors).
  abstract class Sealer
    class Unreadable < Exception
    end

    abstract def seal(plain : String, binding : String) : String
    # Raises `Unreadable` when the key changed.
    abstract def open(sealed : String, binding : String) : String

    def self.binding(name : String) : String
      "setting:#{name}"
    end
  end

  # Without a key (no JOOBQUI_SECRETS_KEY or SESSION_SECRET) nothing can be sealed, and nothing sealed opens.
  class NoSealer < Sealer
    def seal(plain : String, binding : String) : String
      raise Unreadable.new("No key for sealing secrets: set JOOBQUI_SECRETS_KEY")
    end

    def open(sealed : String, binding : String) : String
      raise Unreadable.new
    end
  end

  # Where the database-backed settings are kept. `PgStore` is the `settings` table; `MemoryStore` is for specs.
  abstract class Store
    abstract def rows : Array(Row)
    # Saves *value* as stored (already sealed for a secret); nil removes the row (the default applies again).
    abstract def put(name : String, value : String?, by : String) : Nil

    # The saved values, opened. A sealed value that no longer opens (the key changed) is left out and named in
    # *unreadable*: the default applies to it until it is entered again.
    def read(sealer : Sealer, unreadable : Array(String) = [] of String) : Hash(String, Saved)
      Store.open(rows, sealer, unreadable)
    end

    def self.open(rows : Array(Row), sealer : Sealer, unreadable : Array(String) = [] of String) : Hash(String, Saved)
      saved = {} of String => Saved
      rows.each do |row|
        entry = Catalog[row.name]? || next
        next unless entry.store.database?
        value = if entry.secret?
                  begin
                    sealer.open(row.value, Sealer.binding(row.name))
                  rescue Sealer::Unreadable
                    unreadable << row.name
                    next
                  end
                else
                  row.value
                end
        saved[row.name] = Saved.new(value, row.updated_at, row.updated_by)
      end
      saved
    end

    # Saves every row (already in stored form) or none.
    def put_all(rows : Array({String, String?}), by : String) : Nil
      rows.each { |name, value| put(name, value, by) }
    end

    def write(sealer : Sealer, name : String, value : String?, by : String) : Nil
      entry = Catalog[name]? || raise ArgumentError.new("unknown setting")
      stored = value.try { |plain| entry.secret? ? sealer.seal(plain, Sealer.binding(name)) : plain }
      put(name, stored, by)
    end
  end

  class MemoryStore < Store
    @rows = {} of String => Row
    @lock = Sync::Mutex.new
    # Specs: the next `put_all` raises this, having written nothing.
    property fail_next : Exception? = nil

    # Specs: called inside `put_all`, before the rows are written.
    property on_put : Proc(Nil)? = nil

    def put_all(rows : Array({String, String?}), by : String) : Nil
      @on_put.try(&.call)
      if failure = @fail_next
        @fail_next = nil
        raise failure
      end
      super
    end

    def rows : Array(Row)
      @lock.synchronize { @rows.values }
    end

    def put(name : String, value : String?, by : String) : Nil
      @lock.synchronize do
        if value
          @rows[name] = Row.new(name, value, Time.utc, by)
        else
          @rows.delete(name)
        end
      end
    end
  end
end
