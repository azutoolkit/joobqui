# The registry of error codes, errors/codes.json: this script imports the "joobq" layer and the "pro" layer from the
# JoobQ the app pins (JoobQ Pro is part of the `joobq` shard from 0.9.0: JoobQPro::ErrorCodes, the same shape; JoobQ
# Pro owns JQ-600..799).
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
# `since` is the release of the library that first ships the code (read from lib/joobq/shard.yml; a code already in the
# registry keeps its `since`): JoobQ's codes 0.7.0 and 0.7.2, JoobQ Pro's 0.7.4.
#
# A code a library no longer ships is not dropped by this script: its entry is kept as it is and must carry `retired`
# (JQ-601..605, JoobQ Pro's licensing codes, were retired in 0.9.0, when Pro lost its licence check). Without the mark
# the check fails and names the code.
#
# The API's codes each carry the string `api_code` the error envelope carries; this script never touches them
# (spec/api/error_codes_spec.cr fails when an API error code has no entry).
#
# Usage: script/errors-export [--write]. Without --write: exit 0 when errors/codes.json holds the current codes of JoobQ
# and JoobQ Pro and errors/issued.txt lists them, exit 1 with a summary of the differences when it does not. With
# --write: rewrite errors/codes.json, replacing only the entries of the layers "joobq" and "pro" that the library ships
# (retired entries and every other layer's entries are kept as they are), and add the new codes to errors/issued.txt (the union, in numeric order; a line is never
# removed). Needs neither Redis nor PostgreSQL.
require "json"
require "joobq/src/joobq/error_codes"
require "joobq/src/pro/error_codes"

module ErrorsExport
  ROOT     = File.expand_path("..", __DIR__)
  REGISTRY = File.join(ROOT, "errors", "codes.json")
  ISSUED   = File.join(ROOT, "errors", "issued.txt")
  RANGES   = {
    "joobq" => [{"JQ-100", "JQ-599"}],
    "pro"   => [{"JQ-600", "JQ-799"}],
    "api"   => [{"JQ-800", "JQ-899"}, {"JQ-8000", "JQ-8999"}],
    "sdk"   => [{"JQ-900", "JQ-999"}],
  }

  # A layer this script owns: the library that ships its codes, and that library's version (a new code's `since`).
  record Layer, name : String, version : String, codes : Array(JoobQ::ErrorCode)

  JOOBQ_VERSION = {{ read_file("#{__DIR__}/../lib/joobq/shard.yml").lines.find(&.starts_with?("version:")).split(":")[1].strip }}

  def self.layers : Array(Layer)
    [Layer.new("joobq", JOOBQ_VERSION, JoobQ::ErrorCodes.all), Layer.new("pro", JOOBQ_VERSION, JoobQPro::ErrorCodes.all)]
  end

  # An entry marked `retired`: a code its library no longer ships. It stays in the registry as it is.
  def self.retired?(entry : JSON::Any) : Bool
    !entry["retired"]?.try(&.as_s?).to_s.strip.empty?
  end

  def self.existing : JSON::Any
    File.exists?(REGISTRY) ? JSON.parse(File.read(REGISTRY)) : JSON.parse(%({"codes": []}))
  end

  def self.entries(document : JSON::Any) : Array(JSON::Any)
    document["codes"].as_a
  end

  # One layer's codes as registry entries; a code already in the registry keeps its `since`.
  def self.layer_entries(layer : Layer, registry : Array(JSON::Any)) : Array(JSON::Any)
    known = registry.select { |entry| entry["layer"]?.try(&.as_s?) == layer.name }.to_h { |entry| {entry["code"].as_s, entry} }
    layer.codes.map do |shipped|
      since = known[shipped.code]?.try(&.["since"]?.try(&.as_s?)) || layer.version
      JSON.parse({code: shipped.code, title: shipped.title, summary: shipped.summary, fix: shipped.fix,
                  url: shipped.url, layer: layer.name, since: since}.to_json)
    end
  end

  # Every other layer's entries and the libraries' retired ones as they are, then the libraries'. An entry with a code
  # a library ships is that library's, whatever its layer (and loses a `retired` mark: the code is live again).
  def self.merged(document : JSON::Any) : Array(JSON::Any)
    shipped = layers.flat_map { |layer| layer_entries(layer, entries(document)) }
    names = layers.map(&.name)
    codes = shipped.map(&.["code"].as_s).to_set
    others = entries(document).reject do |entry|
      next true if codes.includes?(entry["code"].as_s)
      names.includes?(entry["layer"]?.try(&.as_s?)) && !retired?(entry)
    end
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

  # What differs between the registry's entries and the wanted ones, the libraries' layers only: whole entries, field by
  # field (title, summary, fix, url, layer and since included). A code the library stopped shipping shows as "not in
  # the registry's source" until its entry is marked `retired`.
  def self.differences(current : Array(JSON::Any), wanted : Array(JSON::Any)) : Array(String)
    names = layers.map(&.name)
    want = wanted.select { |entry| names.includes?(entry["layer"].as_s) }.to_h { |entry| {entry["code"].as_s, entry.as_h} }
    have = current.select { |entry| want.has_key?(entry["code"].as_s) || (names.includes?(entry["layer"]?.try(&.as_s?)) && !retired?(entry)) }
      .to_h { |entry| {entry["code"].as_s, entry.as_h} }
    lines = [] of String
    want.each do |code, entry|
      if found = have[code]?
        fields = (entry.keys | found.keys).reject { |field| entry[field]? == found[field]? }
        lines << "  #{code}: #{fields.join(", ")} differ from the library's" unless fields.empty?
      else
        lines << "  #{code}: missing"
      end
    end
    have.each_key do |code|
      lines << "  #{code}: not in the registry's source (a code the library no longer ships keeps its entry, with \"retired\": \"<version>\")" unless want.has_key?(code)
    end
    lines
  end

  # errors/issued.txt as it should be: its comment lines first, then every code it lists and every code the libraries
  # ship, once each, in numeric order (the list is append-only: nothing is removed).
  def self.issued_text : String
    lines = File.exists?(ISSUED) ? File.read_lines(ISSUED).map(&.strip).reject(&.empty?) : [] of String
    comments, codes = lines.partition(&.starts_with?('#'))
    codes = (codes + layers.flat_map(&.codes.map(&.code))).uniq!.sort_by! { |code| number(code) }
    (comments + codes).join("\n") + "\n"
  end

  def self.run(write : Bool) : Int32
    document = existing
    codes = merged(document)
    wanted = render(codes)
    issued = issued_text
    registry_current = File.exists?(REGISTRY) && File.read(REGISTRY) == wanted
    issued_current = File.exists?(ISSUED) && File.read(ISSUED) == issued
    return 0 if registry_current && issued_current
    if write
      Dir.mkdir_p(File.dirname(REGISTRY))
      File.write(REGISTRY, wanted) unless registry_current
      File.write(ISSUED, issued) unless issued_current
      puts "errors/codes.json rewritten (#{codes.size} codes), errors/issued.txt #{issued_current ? "unchanged" : "updated"}"
      return 0
    end
    STDERR.puts "errors/codes.json or errors/issued.txt is out of date; run script/errors-export --write"
    differences(entries(document), codes).each { |line| STDERR.puts line }
    STDERR.puts "  errors/issued.txt: does not list every shipped code" unless issued_current
    1
  end
end

unknown = ARGV - ["--write"]
abort "usage: script/errors-export [--write]", 2 unless unknown.empty?
exit ErrorsExport.run(ARGV.includes?("--write"))
