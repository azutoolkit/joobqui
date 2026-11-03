module JoobQUI::Api
  # CSV for people who open exports in a spreadsheet. A text that starts like a formula would run as one there
  # (`=HYPERLINK(...)` in an error message, say), so such texts are made plain text with a leading apostrophe.
  module Csv
    FORMULA_STARTS = {'=', '+', '-', '@', '\t', '\r'}

    alias Cell = String | Int32 | Int64 | Float64 | Bool | Nil

    def self.cell(value : Cell) : String
      text = case value
             when String then neutralize(value)
             when Nil    then ""
             else             value.to_s # numbers and booleans never start a formula; a negative number is just a number
             end
      text.each_char.any? { |c| c == ',' || c == '"' || c == '\n' || c == '\r' } ? %("#{text.gsub('"', "\"\"")}") : text
    end

    def self.neutralize(text : String) : String
      first = text[0]?
      first && FORMULA_STARTS.includes?(first) ? "'#{text}" : text
    end

    def self.row(values : Array(Cell)) : String
      values.join(',') { |value| cell(value) }
    end

    def self.build(header : Array(String), rows : Array(Array(Cell))) : String
      String.build do |io|
        io << row(header.map(&.as(Cell))) << "\r\n"
        rows.each { |values| io << row(values) << "\r\n" }
      end
    end
  end
end
