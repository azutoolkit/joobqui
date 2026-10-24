module JoobQUI::Api
  # What a caller may do: look (`viewer`), act on queues, dead letters and workflows (`operator`), and manage who
  # has access (`admin`). Each role includes the ones before it.
  enum Role
    Viewer
    Operator
    Admin

    def at_least?(other : Role) : Bool
      value >= other.value
    end

    # The name used on the wire, in the database and on the command line.
    def wire : String
      to_s.downcase
    end

    # The role a text names (any case, surrounding spaces ignored), or nil.
    def self.from_wire?(text : String?) : Role?
      text.try { |name| parse?(name.strip) }
    end
  end
end
