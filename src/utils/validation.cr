module JoobQUI
  module Validation
    # JID format: alphanumeric with optional dashes, 8-64 characters
    # Common formats: UUID-style, nanoid-style, or custom identifiers
    JID_PATTERN = /\A[a-zA-Z0-9\-_]{8,64}\z/

    # Validates Job ID format
    # Returns the JID if valid, nil if invalid
    def self.validate_jid(jid : String?) : String?
      return nil if jid.nil? || jid.empty?
      return nil unless jid =~ JID_PATTERN
      jid
    end

    # Validates and returns JID, or returns error response data
    def self.validate_jid!(jid : String?) : String
      validated = validate_jid(jid)
      raise InvalidJIDError.new("Invalid job ID format") if validated.nil?
      validated
    end

    # Validates queue name format
    # Queue names should be alphanumeric with underscores/dashes, 1-128 characters
    QUEUE_NAME_PATTERN = /\A[a-zA-Z0-9_\-]{1,128}\z/

    def self.validate_queue_name(name : String?) : String?
      return nil if name.nil? || name.empty?
      return nil unless name =~ QUEUE_NAME_PATTERN
      name
    end

    # Validates page number
    def self.validate_page(value : String?, default : Int32 = 1, max : Int32 = 10000) : Int32
      page = value.try(&.to_i?) || default
      page.clamp(1, max)
    end

    # Validates per_page value
    def self.validate_per_page(value : String?, default : Int32 = 25, max : Int32 = 100) : Int32
      per_page = value.try(&.to_i?) || default
      per_page.clamp(1, max)
    end

    # Validates positive Int64 ID
    def self.validate_id(value : String?) : Int64?
      return nil if value.nil?
      id = value.to_i64?
      return nil if id.nil? || id <= 0
      id
    end

    # Extracts JID from JSON job data string
    # Returns nil if JSON is invalid or JID is missing
    def self.extract_jid_from_json(job_data : String) : String?
      parsed = JSON.parse(job_data)
      parsed["jid"]?.try(&.as_s)
    rescue JSON::Error
      nil
    end

    # Extracts queue name from JSON job data string
    # Returns nil if JSON is invalid or queue is missing
    def self.extract_queue_from_json(job_data : String) : String?
      parsed = JSON.parse(job_data)
      parsed["queue"]?.try(&.as_s)
    rescue JSON::Error
      nil
    end

    class InvalidJIDError < Exception; end
  end
end
