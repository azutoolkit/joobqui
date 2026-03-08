require "json"
require "./base_service"

module JoobQUI
  class LogService < BaseService
    LOG_FILE_PATH      = "logs/joobqui.log"
    MAX_LINES_PER_PAGE = 100

    def initialize
      super
      ensure_log_directory_exists
    end

    def self.instance
      @@instance ||= new
    end

    # Write a log entry to the file
    def write_log_entry(severity : String, message : String, source : String? = nil, exception : String? = nil)
      timestamp = Time.utc.to_s("%Y-%m-%d %H:%M:%S.%L")
      hostname = System.hostname
      pid = Process.pid

      File.open(LOG_FILE_PATH, "a") do |file|
        json_string = JSON.build do |json|
          json.object do
            json.field "timestamp", timestamp
            json.field "host", hostname
            json.field "pid", pid
            json.field "severity", severity.upcase
            json.field "message", message
            json.field "source", source if source
            json.field "exception", exception if exception
          end
        end
        file.puts json_string
      end
    rescue ex
      # Fallback to console if file writing fails
      puts "Failed to write log entry: #{ex.message}"
    end

    # Read logs with pagination (newest first, reverse chronological order)
    def read_logs(page : Int32 = 1, search_query : String? = nil)
      return {
        "logs"         => JSON::Any.new([] of JSON::Any),
        "total_pages"  => JSON::Any.new(0),
        "current_page" => JSON::Any.new(page),
        "total_lines"  => JSON::Any.new(0),
        "has_more"     => JSON::Any.new(false),
      } unless File.exists?(LOG_FILE_PATH)

      lines = File.read_lines(LOG_FILE_PATH)

      # Apply search filter if provided
      if search_query && !search_query.strip.empty?
        lines = lines.select { |line| line.downcase.includes?(search_query.downcase) }
      end

      # Reverse the lines so newest logs are first
      lines = lines.reverse

      # Calculate pagination
      total_pages = (lines.size.to_f / MAX_LINES_PER_PAGE).ceil.to_i
      start_index = (page - 1) * MAX_LINES_PER_PAGE
      end_index = start_index + MAX_LINES_PER_PAGE - 1

      # Get the page of logs (already in reverse chronological order)
      page_lines = lines[start_index..end_index]? || [] of String

      # Parse JSON lines
      logs = page_lines.map do |line|
        begin
          JSON.parse(line)
        rescue
          # Handle malformed JSON lines
          JSON::Any.new({
            "timestamp" => JSON::Any.new(Time.utc.to_s("%Y-%m-%d %H:%M:%S.%L")),
            "severity"  => JSON::Any.new("ERROR"),
            "message"   => JSON::Any.new("Malformed log entry: #{line}"),
            "host"      => JSON::Any.new(System.hostname),
            "pid"       => JSON::Any.new(Process.pid),
          })
        end
      end

      {
        "logs"         => JSON::Any.new(logs),
        "total_pages"  => JSON::Any.new(total_pages),
        "current_page" => JSON::Any.new(page),
        "total_lines"  => JSON::Any.new(lines.size),
        "has_more"     => JSON::Any.new(page < total_pages),
      }
    end

    # Get log file statistics
    def log_stats : Hash(String, String | Int32 | Int64 | Nil)
      return {
        "size"          => 0_i64,
        "lines"         => 0,
        "last_modified" => nil,
      } of String => String | Int32 | Int64 | Nil unless File.exists?(LOG_FILE_PATH)

      stat = File.info(LOG_FILE_PATH)
      lines = File.read_lines(LOG_FILE_PATH).size

      {
        "size"          => stat.size,
        "lines"         => lines,
        "last_modified" => stat.modification_time.to_s("%Y-%m-%d %H:%M:%S"),
      } of String => String | Int32 | Int64 | Nil
    end

    # Clear the log file
    def clear_logs
      File.delete(LOG_FILE_PATH) if File.exists?(LOG_FILE_PATH)
      ensure_log_directory_exists
    end

    private def ensure_log_directory_exists
      Dir.mkdir_p("logs") unless Dir.exists?("logs")
    end
  end
end
