# The registry of error codes, errors/codes.json: this script imports the "joobq" layer from the JoobQ the app pins.
#
# Codes are permanent: never renumber a code, never reuse a retired one, never change what a code means. Ranges:
# JQ-1xx..5xx JoobQ, 6xx Pro licensing, 7xx Pro workflows, 8xx API, gateway and console, 9xx SDKs. Within its range a
# code is assigned in order as it is added: the next number after the last one given (in 8xx, once JQ-899 is given, the
# lowest number never given). The number says nothing about the code's area.
#
# `since` is the family release that first shipped the code: JoobQ, JoobQ Pro, the server and the SDKs share one
# version number.
#
# The 8xx codes are the API's (layer "api", or "console" for codes only the console raises), each with the string
# `api_code` the error envelope carries; this script never touches them (spec/api/error_codes_spec.cr fails when an
# API error code has no entry).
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

  # Every other layer's entries as they are, then JoobQ's. An entry with one of JoobQ's codes is JoobQ's, whatever its layer.
  def self.merged(document : JSON::Any) : Array(JSON::Any)
    shipped = joobq_entries(entries(document))
    codes = shipped.map(&.["code"].as_s).to_set
    others = entries(document).reject { |entry| entry["layer"]?.try(&.as_s?) == LAYER || codes.includes?(entry["code"].as_s) }
    (others + shipped).sort_by! { |entry| entry["code"].as_s }
  end

  def self.render(codes : Array(JSON::Any)) : String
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

  # What differs between the registry's entries and the wanted ones, JoobQ's layer only: whole entries, field by field
  # (title, summary, fix, url, layer and since included).
  def self.differences(current : Array(JSON::Any), wanted : Array(JSON::Any)) : Array(String)
    want = wanted.select { |entry| entry["layer"].as_s == LAYER }.to_h { |entry| {entry["code"].as_s, entry.as_h} }
    have = current.select { |entry| want.has_key?(entry["code"].as_s) || entry["layer"]?.try(&.as_s?) == LAYER }
      .to_h { |entry| {entry["code"].as_s, entry.as_h} }
    lines = [] of String
    want.each do |code, entry|
      if found = have[code]?
        fields = (entry.keys | found.keys).reject { |field| entry[field]? == found[field]? }
        lines << "  #{code}: #{fields.join(", ")} differ from JoobQ's" unless fields.empty?
      else
        lines << "  #{code}: missing"
      end
    end
    have.each_key { |code| lines << "  #{code}: not in the registry's source" unless want.has_key?(code) }
    lines
  end

  def self.run(write : Bool) : Int32
    document = existing
    wanted = render(merged(document))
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
