module JoobQUI
  # Utility class to parse cron expressions into human-readable format
  class CronParser
    MONTHS = ["", "January", "February", "March", "April", "May", "June",
              "July", "August", "September", "October", "November", "December"]

    DAYS_OF_WEEK = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    def self.parse_to_human(cron_expression : String) : String
      parts = cron_expression.strip.split(/\s+/)
      return "Invalid cron expression" if parts.size < 5

      minute = parts[0]
      hour = parts[1]
      day_of_month = parts[2]
      month = parts[3]
      day_of_week = parts[4]

      # Handle special cases first
      case cron_expression.strip
      when "@yearly", "@annually"
        return "Once a year (January 1st at midnight)"
      when "@monthly"
        return "Once a month (1st day at midnight)"
      when "@weekly"
        return "Once a week (Sunday at midnight)"
      when "@daily", "@midnight"
        return "Once a day (at midnight)"
      when "@hourly"
        return "Once an hour"
      end

      # Parse each component
      minute_desc = parse_minute(minute)
      hour_desc = parse_hour(hour)
      day_desc = parse_day_of_month(day_of_month)
      month_desc = parse_month(month)
      dow_desc = parse_day_of_week(day_of_week)

      # Build the description
      build_description(minute_desc, hour_desc, day_desc, month_desc, dow_desc)
    end

    private def self.parse_minute(minute : String) : String
      case minute
      when "*"
        "every minute"
      when "*/2"
        "every 2 minutes"
      when "*/5"
        "every 5 minutes"
      when "*/10"
        "every 10 minutes"
      when "*/15"
        "every 15 minutes"
      when "*/30"
        "every 30 minutes"
      else
        if minute =~ /^\d+$/
          "at minute #{minute}"
        elsif minute =~ /^(\d+)-(\d+)$/
          "at minutes #{$1} through #{$2}"
        elsif minute =~ /^(\d+)-(\d+)\/(\d+)$/
          "every #{$3} minutes from #{$1} through #{$2}"
        else
          "at minute #{minute}"
        end
      end
    end

    private def self.parse_hour(hour : String) : String
      case hour
      when "*"
        "every hour"
      when "0"
        "at midnight"
      when "12"
        "at noon"
      else
        if hour =~ /^\d+$/
          hour_num = hour.to_i
          if hour_num == 0
            "at midnight"
          elsif hour_num < 12
            "at #{hour_num}:00 AM"
          elsif hour_num == 12
            "at noon"
          else
            "at #{(hour_num - 12)}:00 PM"
          end
        elsif hour =~ /^(\d+)-(\d+)$/
          start_hour = $1.to_i
          end_hour = $2.to_i
          "from #{format_hour(start_hour)} to #{format_hour(end_hour)}"
        elsif hour =~ /^(\d+)-(\d+)\/(\d+)$/
          "every #{$3} hours from #{$1} to #{$2}"
        else
          "at hour #{hour}"
        end
      end
    end

    private def self.parse_day_of_month(day : String) : String
      case day
      when "*"
        "every day"
      when "1"
        "on the 1st"
      when "2"
        "on the 2nd"
      when "3"
        "on the 3rd"
      else
        if day =~ /^\d+$/
          day_num = day.to_i
          if day_num == 1
            "on the 1st"
          elsif day_num == 2
            "on the 2nd"
          elsif day_num == 3
            "on the 3rd"
          elsif day_num == 21
            "on the 21st"
          elsif day_num == 22
            "on the 22nd"
          elsif day_num == 23
            "on the 23rd"
          elsif day_num == 31
            "on the 31st"
          else
            "on the #{day_num}th"
          end
        elsif day =~ /^(\d+)-(\d+)$/
          "from the #{$1}th to the #{$2}th"
        else
          "on day #{day}"
        end
      end
    end

    private def self.parse_month(month : String) : String
      case month
      when "*"
        "every month"
      else
        if month =~ /^\d+$/
          month_num = month.to_i
          if month_num >= 1 && month_num <= 12
            "in #{MONTHS[month_num]}"
          else
            "in month #{month}"
          end
        elsif month =~ /^(\d+)-(\d+)$/
          start_month = $1.to_i
          end_month = $2.to_i
          if start_month >= 1 && start_month <= 12 && end_month >= 1 && end_month <= 12
            "from #{MONTHS[start_month]} to #{MONTHS[end_month]}"
          else
            "in months #{month}"
          end
        else
          "in month #{month}"
        end
      end
    end

    private def self.parse_day_of_week(dow : String) : String
      case dow
      when "*"
        "every day of the week"
      when "0", "7"
        "on Sunday"
      when "1"
        "on Monday"
      when "2"
        "on Tuesday"
      when "3"
        "on Wednesday"
      when "4"
        "on Thursday"
      when "5"
        "on Friday"
      when "6"
        "on Saturday"
      else
        if dow =~ /^\d+$/
          dow_num = dow.to_i
          if dow_num >= 0 && dow_num <= 6
            "on #{DAYS_OF_WEEK[dow_num]}"
          else
            "on day #{dow}"
          end
        elsif dow =~ /^(\d+)-(\d+)$/
          start_dow = $1.to_i
          end_dow = $2.to_i
          if start_dow >= 0 && start_dow <= 6 && end_dow >= 0 && end_dow <= 6
            "from #{DAYS_OF_WEEK[start_dow]} to #{DAYS_OF_WEEK[end_dow]}"
          else
            "on days #{dow}"
          end
        else
          "on day #{dow}"
        end
      end
    end

    private def self.format_hour(hour : Int32) : String
      if hour == 0
        "midnight"
      elsif hour < 12
        "#{hour}:00 AM"
      elsif hour == 12
        "noon"
      else
        "#{hour - 12}:00 PM"
      end
    end

    private def self.build_description(minute_desc : String, hour_desc : String,
                                       day_desc : String, month_desc : String,
                                       dow_desc : String) : String
      # Handle common patterns
      if minute_desc == "every minute" && hour_desc == "every hour" &&
         day_desc == "every day" && month_desc == "every month" && dow_desc == "every day of the week"
        return "Every minute"
      end

      if minute_desc == "every minute" && hour_desc == "every hour" &&
         day_desc == "every day" && month_desc == "every month"
        return "Every minute"
      end

      if minute_desc == "every minute" && hour_desc == "every hour" &&
         day_desc == "every day"
        return "Every minute"
      end

      if minute_desc == "every minute" && hour_desc == "every hour"
        return "Every minute"
      end

      if minute_desc == "every minute"
        return "Every minute"
      end

      # Build specific descriptions
      parts = [] of String

      # Add time components
      if hour_desc != "every hour"
        parts << hour_desc
      end

      if minute_desc != "every minute" && !minute_desc.includes?("every")
        parts << minute_desc
      elsif minute_desc.includes?("every") && hour_desc == "every hour"
        parts << minute_desc
      end

      # Add day components
      if day_desc != "every day" && month_desc != "every month"
        parts << day_desc
        parts << month_desc
      elsif day_desc != "every day"
        parts << day_desc
      elsif month_desc != "every month"
        parts << month_desc
      end

      # Add day of week
      if dow_desc != "every day of the week" && dow_desc != "every day"
        parts << dow_desc
      end

      if parts.empty?
        "Every minute"
      else
        parts.join(" ")
      end
    end
  end
end
