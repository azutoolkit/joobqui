require "log"

module JoobQUI::Api
  # The search attribute names a deployment declares in `JOOBQUI_WORKFLOW_ATTRIBUTES` (`customer:keyword,total:int`),
  # registered with the workflow engine when the server starts. A name's type is final once registered, and registering
  # again with the same type does nothing, so every instance may declare the same list.
  module DeclaredAttributes
    LOG = ::Log.for("joobqui.workflow_attributes")

    # The wire names of the engine's types.
    TYPES = JoobQPro::Workflows::AttributeType.values.to_h { |type| {type.wire, type} }

    record Declared, name : String, type : JoobQPro::Workflows::AttributeType

    # An entry that is not `name:type` with a known type is a typo: it is logged and skipped, and the rest still apply.
    def self.parse(text : String?) : Array(Declared)
      declared = [] of Declared
      text.to_s.split(',').each do |entry|
        entry = entry.strip
        next if entry.empty?

        name, colon, type = entry.partition(':')
        known = TYPES[type.strip.downcase]?
        if colon.empty? || known.nil? || !JoobQPro::Workflows::SearchAttributes::NAME_PATTERN.matches?(name.strip)
          LOG.warn { "JOOBQUI_WORKFLOW_ATTRIBUTES entry #{Api.clean(entry, 80).inspect} is not name:type (types: #{TYPES.keys.join(", ")}); skipped" }
          next
        end
        declared << Declared.new(name.strip, known)
      end
      declared
    end

    def self.from_env(value : String? = ENV["JOOBQUI_WORKFLOW_ATTRIBUTES"]?) : Array(Declared)
      parse(value)
    end

    # Registers each name; one the engine refuses (another type is registered, too many names) is logged and the rest go on.
    def self.register(visibility : JoobQPro::Workflows::Visibility, declared : Array(Declared)) : Nil
      declared.each do |attribute|
        visibility.register(attribute.name, attribute.type)
      rescue ex : JoobQPro::Workflows::AttributeError
        LOG.error { "Search attribute #{attribute.name} was not registered: #{Api.clean(ex.message.to_s, 200)}" }
      end
    end
  end
end
