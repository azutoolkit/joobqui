# The registry of error codes, errors/codes.json: this script imports the "joobq" layer from the JoobQ the app pins.
#
# Codes are permanent: never renumber a code, never reuse one, never change what a code means. errors/issued.txt is the
# append-only list of every code ever given (spec/errors_registry_spec.cr checks both ways): a new code is appended to
# it, and a code that is no longer raised stays in the registry with `"retired": "<version>"` (its page stays up), never
# removed. The number says nothing about the code's area: within its range a code takes the next number after the
# highest one given.
#
# Ranges (`ranges` in the file: per layer, a list of [from, to] pairs, in the order they are used):
# - joobq JQ-100..599 (JoobQ), pro JQ-600..799 (Pro licensing, then Pro workflows): three digits.
# - api (layer "api", or "console" for codes only the console raises) JQ-800..899, then JQ-8000..8999. JQ-800..899 is
#   closed: every new API or console code takes the next number from JQ-8000 upward (the highest four-digit API code
#   plus one). Its numbers never given (800, 834, 835..839, 844..849, 865..869, 874..879) stay unassigned for good.
# - sdk JQ-900..999; once it is full the SDKs continue the same way at four digits, from JQ-9000 (a second pair then).
# The registry is sorted by number, so JQ-8000 comes after JQ-999.
#
# `since` is the family release a code first ships in; the family version is 0.7.2 (JoobQ and Pro are tagged 0.7.2;
# `script/bump 0.7.2` puts the server and the SDKs there before the first release).
#
# The API's codes each carry the string `api_code` the error envelope carries; this script never touches them
# (spec/api/error_codes_spec.cr fails when an API error code has no entry).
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
  RANGES   = {
    "joobq" => [{"JQ-100", "JQ-599"}],
    "pro"   => [{"JQ-600", "JQ-799"}],
    "api"   => [{"JQ-800", "JQ-899"}, {"JQ-8000", "JQ-8999"}],
    "sdk"   => [{"JQ-900", "JQ-999"}],
  }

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
    (others + shipped).sort_by! { |entry| number(entry["code"].as_s) }
  end

  # A code's number (`JQ-8000` => 8000): the registry's order.
  def self.number(code : String) : Int32
    code.lchop("JQ-").to_i
  end

  def self.render(codes : Array(JSON::Any)) : String
    JSON.build(indent: "  ") do |json|
      json.object do
        json.field "format", 1
        json.field "ranges" do
          json.object do
            RANGES.each do |layer, pairs|
              json.field(layer) { json.array { pairs.each { |(from, to)| json.array { json.string from; json.string to } } } }
            end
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
