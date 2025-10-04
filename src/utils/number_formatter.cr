module JoobQUI
  module NumberFormatter
    # Format a number with commas for thousands separators
    def self.format_with_commas(number : Int64 | Float64) : String
      number.to_s.reverse.gsub(/(\d{3})(?=\d)/, "\\1,").reverse
    end

    # Format a number with abbreviated notation (K, M, B, T)
    def self.format_abbreviated(number : Int64 | Float64) : String
      return "0" if number == 0

      abs_number = number.abs
      sign = number < 0 ? "-" : ""

      case abs_number
      when 0...1_000
        "#{sign}#{abs_number.to_i64}"
      when 1_000...1_000_000
        "#{sign}#{(abs_number / 1_000.0).round(1)}K"
      when 1_000_000...1_000_000_000
        "#{sign}#{(abs_number / 1_000_000.0).round(1)}M"
      when 1_000_000_000...1_000_000_000_000
        "#{sign}#{(abs_number / 1_000_000_000.0).round(1)}B"
      else
        "#{sign}#{(abs_number / 1_000_000_000_000.0).round(1)}T"
      end
    end

    # Format a number with both commas and abbreviated notation
    def self.format_display(number : Int64 | Float64) : String
      abs_number = number.abs
      return "0" if abs_number == 0

      sign = number < 0 ? "-" : ""

      case abs_number
      when 0...1_000
        "#{sign}#{abs_number.to_i64}"
      when 1_000...1_000_000
        "#{sign}#{format_with_commas(abs_number.to_i64)}"
      when 1_000_000...1_000_000_000
        "#{sign}#{(abs_number / 1_000_000.0).round(1)}M"
      when 1_000_000_000...1_000_000_000_000
        "#{sign}#{(abs_number / 1_000_000_000.0).round(1)}B"
      else
        "#{sign}#{(abs_number / 1_000_000_000_000.0).round(1)}T"
      end
    end

    # Format a percentage with proper decimal places
    def self.format_percentage(number : Float64, decimal_places : Int32 = 2) : String
      "#{number.round(decimal_places)}%"
    end

    # Format a rate (jobs per second, etc.)
    def self.format_rate(number : Float64, unit : String = "/s", decimal_places : Int32 = 2) : String
      "#{number.round(decimal_places)}#{unit}"
    end

    # Format time duration in seconds to human readable format
    def self.format_duration(seconds : Float64) : String
      return "0s" if seconds <= 0

      if seconds < 1
        "#{(seconds * 1000).round(0)}ms"
      elsif seconds < 60
        "#{seconds.round(2)}s"
      elsif seconds < 3600
        minutes = (seconds / 60).floor
        remaining_seconds = (seconds % 60).round(0)
        "#{minutes}m #{remaining_seconds}s"
      else
        hours = (seconds / 3600).floor
        remaining_minutes = ((seconds % 3600) / 60).floor
        "#{hours}h #{remaining_minutes}m"
      end
    end
  end
end
