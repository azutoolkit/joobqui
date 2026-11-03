require "base64"

module JoobQUI::Api
  # Opaque cursors over offset-paged lists: `{items, next_cursor}`.
  module Cursor
    MAX_OFFSET = 1_000_000

    def self.encode(offset : Int32) : String
      Base64.urlsafe_encode("o:#{offset}", padding: false)
    end

    def self.decode(cursor : String?) : Int32
      return 0 unless cursor

      text = Base64.decode_string(cursor)
      offset = text.starts_with?("o:") ? text[2..].to_i? : nil
      raise Invalid.new("Bad cursor") unless offset && (0..MAX_OFFSET).includes?(offset)

      offset
    rescue Base64::Error
      raise Invalid.new("Bad cursor")
    end

    # Reads one page from a source that can return `limit + 1` rows, so "is there more" costs nothing extra.
    def self.page(offset : Int32, limit : Int32, fetch : Proc(Int32, Int32, Array(T))) : Views::Page(T) forall T
      rows = fetch.call(offset, limit + 1)
      more = rows.size > limit
      Views::Page(T).new(rows.first(limit), more ? encode(offset + limit) : nil)
    end
  end
end
