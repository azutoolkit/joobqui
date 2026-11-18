# The registry of error codes, errors/codes.json: this script imports the "joobq" layer from the JoobQ the app pins.
#
# Codes are permanent: never renumber a code, never reuse a retired one, never change what a code means. Add new
# codes at the end of their range. Ranges: JQ-1xx..5xx JoobQ, 6xx Pro licensing, 7xx Pro workflows, 8xx API,
# gateway and console, 9xx SDKs.
#
# The 8xx codes are the API's (layer "api", or "console" for codes only the console raises), each with the string
# `api_code` the error envelope carries; this script never touches them. Groups of ten, numbered for good:
#   80x authentication and sessions    81x access and roles             82x request validation and media
#   83x conflicts and limits           84x licence and Pro              85x settings and setup
#   86x SDK gateway                    87x workflows and jobs           88x server and availability
# A new API error code gets the next free number of its group (spec/api/error_codes_spec.cr fails without an entry).
#
# Usage: script/errors-export [--write]. Without --write: exit 0 when errors/codes.json holds JoobQ's current codes,
# exit 1 with a summary of the differences when it does not. With --write: rewrite the file, replacing only the
# entries of layer "joobq" (every other layer's entries are kept as they are). Needs neither Redis nor PostgreSQL.
require "json"
require "joobq/src/joobq/error_codes"

module ErrorsExport
  ROOT     = File.expand_path("..", __DIR__)
  REGISTRY = File.join(ROOT, "errors", "codes.json")
  LAYER    = "joobq"
  VERSION  = {{ read_file("#{__DIR__}/../lib/joobq/shard.yml").lines.find(&.starts_with?("version:")).split(":")[1].strip }}
  RANGES   = {"joobq" => {"JQ-100", "JQ-599"}, "pro" => {"JQ-600", "JQ-799"}, "api" => {"JQ-800", "JQ-899"}, "sdk" => {"JQ-900", "JQ-999"}}

  def self.existing : JSON::Any
    File.exists?(REGISTRY) ? JSON.parse(File.read(REGISTRY)) : JSON.parse(%({"codes": []}))
  end

  def self.entries(document : JSON::Any) : Array(JSON::Any)
    document["codes"].as_a
  end

  # JoobQ's codes as registry entries; a code already in the registry keeps its `since`.
  def self.joobq_entries(registry : Array(JSON::Any)) : Array(JSON::Any)
    known = registry.select { |entry| entry["layer"]?.try(&.as_s?) == LAYER }.to_h { |entry| {entry["code"].as_s, entry} }
    JoobQ::ErrorCodes.all.map do |shipped|
      since = known[shipped.code]?.try(&.["since"]?.try(&.as_s?)) || VERSION
      JSON.parse({code: shipped.code, title: shipped.title, summary: shipped.summary, fix: shipped.fix,
                  url: shipped.url, layer: LAYER, since: since}.to_json)
    end
  end

  def self.merged(document : JSON::Any) : Array(JSON::Any)
    others = entries(document).reject { |entry| entry["layer"]?.try(&.as_s?) == LAYER }
    (others + joobq_entries(entries(document))).sort_by! { |entry| entry["code"].as_s }
  end

  def self.render(document : JSON::Any, codes : Array(JSON::Any)) : String
    JSON.build(indent: "  ") do |json|
      json.object do
        json.field "format", 1
        json.field "ranges" do
          json.object do
            RANGES.each { |layer, (from, to)| json.field(layer) { json.array { json.string from; json.string to } } }
          end
        end
        json.field "codes" do
          json.array { codes.each(&.to_json(json)) }
        end
      end
    end + "\n"
  end

  def self.differences(current : Array(JSON::Any), wanted : Array(JSON::Any)) : Array(String)
    have = current.to_h { |entry| {entry["code"].as_s, entry} }
    want = wanted.to_h { |entry| {entry["code"].as_s, entry} }
    lines = [] of String
    want.each do |code, entry|
      lines << "  #{code}: missing" unless have.has_key?(code)
      lines << "  #{code}: differs from JoobQ's" if have.has_key?(code) && have[code] != entry
    end
    have.each_key { |code| lines << "  #{code}: not in the registry's source" unless want.has_key?(code) }
    lines
  end

  def self.run(write : Bool) : Int32
    document = existing
    wanted = render(document, merged(document))
    return 0 if File.exists?(REGISTRY) && File.read(REGISTRY) == wanted
    if write
      Dir.mkdir_p(File.dirname(REGISTRY))
      File.write(REGISTRY, wanted)
      puts "errors/codes.json rewritten (#{merged(document).size} codes)"
      return 0
    end
    STDERR.puts "errors/codes.json is out of date; run script/errors-export --write"
    differences(entries(document), merged(document)).each { |line| STDERR.puts line }
    1
  end
end

unknown = ARGV - ["--write"]
abort "usage: script/errors-export [--write]", 2 unless unknown.empty?
exit ErrorsExport.run(ARGV.includes?("--write"))
