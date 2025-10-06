module JoobQUI
  class FileLogBackend < Log::Backend
    def initialize(@log_service : LogService)
      super()
    end

    def write(entry : Log::Entry)
      # Format the log entry
      message = entry.message
      severity = entry.severity.to_s.downcase
      source = entry.source

      # Handle exceptions
      exception = nil
      if entry.data.is_a?(Exception)
        exception = entry.data.to_s
      end

      # Write to file via log service
      @log_service.write_log_entry(severity, message, source, exception)
    end
  end
end
