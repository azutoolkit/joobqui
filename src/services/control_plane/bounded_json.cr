module JoobQUI::ControlPlane
  module BoundedJSON
    # Scan before recursive JSON parsing; braces inside escaped strings do not
    # count. Syntax remains the JSON parser's responsibility.
    def self.depth(text : String) : Int32
      depth = 0
      maximum = 0
      quoted = false
      escaped = false
      text.each_char do |char|
        if quoted
          if escaped
            escaped = false
          elsif char == '\\'
            escaped = true
          elsif char == '"'
            quoted = false
          end
        elsif char == '"'
          quoted = true
        elsif char == '{' || char == '['
          depth += 1
          maximum = Math.max(depth, maximum)
        elsif char == '}' || char == ']'
          depth -= 1
        end
      end
      maximum
    end
  end
end
