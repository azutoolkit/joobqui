require "crinja"
require "file_utils"

module JoobQUI
  # Exports the canonical Polyglot SDK Gateway OpenAPI 3.1 specification (`openapi/joobq-sdk.openapi.json`)
  # and renders the 9 thin language SDKs (`Go`, `Ruby`, `Python`, `Java`, `Rust`, `TypeScript`, `PHP`, `.NET`, `Elixir`)
  # from Crinja (Jinja2) templates under `templates/sdks/<lang>/`.
  module SdkGenerator
    LANGUAGES = %w[go ruby python java rust typescript php dotnet elixir]

    def self.openapi_json : String
      store = JoobQ::RedisStore.instance
      workflows = JoobQPro::Workflows::Store.new(store.redis)
      # Building the OpenAPI document only registers endpoints; it never drives the engine, so a missing Pro licence
      # must not stop `sdk:generate`. The client is nil without one (see JoobQUI::Pro).
      client = JoobQUI::Pro.try { JoobQPro::Workflows::Client.new(workflows) }
      gateway = Api::Resources::SdkGateway.new(store, workflows, client, VERSION)
      doc = JSON.parse(gateway.openapi_document.to_json)
      JSON.build(indent: 2) { |builder| canonical_json(doc, builder) } + "\n"
    end

    def self.export_openapi(output_path : String = "openapi/joobq-sdk.openapi.json") : String
      FileUtils.mkdir_p(File.dirname(output_path))
      content = openapi_json
      File.write(output_path, content)
      output_path
    end

    def self.generate_all(templates_dir : String = "templates/sdks", output_dir : String = "sdks",
                          only_lang : String? = nil) : Array(String)
      targets = only_lang ? [only_lang.strip.downcase] : LANGUAGES
      unknown = targets - LANGUAGES
      raise ArgumentError.new("Unknown SDK language #{unknown.first.inspect} (one of #{LANGUAGES.join(", ")})") unless unknown.empty?

      spec = JSON.parse(openapi_json)
      operations = extract_operations(spec)
      env = Crinja.new
      written = [] of String

      targets.each do |lang|
        lang_tpl_dir = File.join(templates_dir, lang)
        raise ArgumentError.new("Unknown SDK language #{lang.inspect} (no templates in #{lang_tpl_dir})") unless Dir.exists?(lang_tpl_dir)

        walk_templates(lang_tpl_dir).sort!.each do |tpl_path|
          rel = tpl_path.lchop(lang_tpl_dir + "/").rchop(".j2")
          dest_path = File.join(output_dir, lang, rel)
          FileUtils.mkdir_p(File.dirname(dest_path))

          template = env.from_string(File.read(tpl_path))
          rendered = template.render({
            "version"    => VERSION,
            "language"   => lang,
            "operations" => operations,
            "title"      => spec["info"]["title"].as_s,
          })
          File.write(dest_path, rendered)
          written << dest_path
        end
      end
      written
    end

    private def self.extract_operations(spec : JSON::Any) : Array(Hash(String, String))
      ops = [] of Hash(String, String)
      spec["paths"].as_h.each do |path, methods|
        methods.as_h.each do |http_method, details|
          ops << {
            "method"       => http_method.upcase,
            "path"         => path,
            "operation_id" => details["operationId"]?.try(&.as_s?) || "",
            "summary"      => details["summary"]?.try(&.as_s?) || "",
          }
        end
      end
      ops.sort_by! { |o| "#{o["path"]} #{o["method"]}" }
    end

    private def self.walk_templates(dir : String) : Array(String)
      found = [] of String
      Dir.each_child(dir) do |entry|
        full = File.join(dir, entry)
        if File.directory?(full)
          found.concat(walk_templates(full))
        elsif entry.ends_with?(".j2")
          found << full
        end
      end
      found
    end

    private def self.canonical_json(node : JSON::Any, builder : JSON::Builder) : Nil
      if hash = node.as_h?
        builder.object do
          hash.keys.sort!.each do |key|
            builder.string(key)
            canonical_json(hash[key], builder)
          end
        end
      elsif list = node.as_a?
        builder.array { list.each { |item| canonical_json(item, builder) } }
      else
        node.to_json(builder)
      end
    end
  end
end
