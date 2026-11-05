require "crinja"
require "file_utils"

module JoobQUI
  # Exports the canonical Polyglot SDK Gateway OpenAPI 3.1 specification (`openapi/joobq-sdk.openapi.json`)
  # and renders the 8 thin language SDKs (`Go`, `Ruby`, `Python`, `Java`, `Rust`, `TypeScript`, `PHP`, `.NET`)
  # from Crinja (Jinja2) templates under `templates/sdks/<lang>/`.
  module SdkGenerator
    LANGUAGES = %w[go ruby python java rust typescript php dotnet]

    # The one version of the 8 published SDK packages, stamped into every package's metadata and its code
    # (`sdk_version` in the worker registration). `.github/workflows/sdk-release.yml` publishes it when the tag
    # `sdk-v<SDK_VERSION>` is pushed, and refuses a tag that does not match. Raise it for every release.
    SDK_VERSION = "0.1.0"
    # Where the packages say their source lives (the repository is private; see docs/reference/worker-sdk.md).
    SDK_REPOSITORY = "https://github.com/azutoolkit/joobqui"
    # The packages' homepage: the public SDK reference on the website (website/astro.config.mjs, SITE_URL).
    SDK_DOCS = "https://joobq-website.onrender.com/docs/reference/worker-sdk"
    # Templates rendered into every language's folder (the licence text).
    SHARED_DIR = "_all"

    def self.openapi_json : String
      store = JoobQ::RedisStore.instance
      workflows = JoobQPro::Workflows::Store.new(store.redis)
      client = JoobQPro::Workflows::Client.new(workflows)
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
      spec = JSON.parse(openapi_json)
      operations = extract_operations(spec)
      env = Crinja.new

      targets = only_lang ? [only_lang.strip.downcase] : LANGUAGES
      written = [] of String

      shared_dir = File.join(templates_dir, SHARED_DIR)
      shared = Dir.exists?(shared_dir) ? walk_templates(shared_dir).sort!.map { |path| {path, shared_dir} } : [] of {String, String}

      targets.each do |lang|
        lang_tpl_dir = File.join(templates_dir, lang)
        raise ArgumentError.new("Unknown SDK language #{lang.inspect} (no templates in #{lang_tpl_dir})") unless Dir.exists?(lang_tpl_dir) && lang != SHARED_DIR

        (walk_templates(lang_tpl_dir).sort!.map { |path| {path, lang_tpl_dir} } + shared).each do |tpl_path, base|
          rel = tpl_path.lchop(base + "/").rchop(".j2")
          dest_path = File.join(output_dir, lang, rel)
          FileUtils.mkdir_p(File.dirname(dest_path))

          template = env.from_string(File.read(tpl_path))
          rendered = template.render({
            "version"    => SDK_VERSION,
            "repository" => SDK_REPOSITORY,
            "docs"       => SDK_DOCS,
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
