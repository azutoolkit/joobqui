# Writes (or with --check verifies) spec/golden/openapi.json, the console API's OpenAPI 3.1 document in canonical form.
require "../src/services/api"

private def canonical_json(node : JSON::Any, builder : JSON::Builder) : Nil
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

private def render_canonical(node : JSON::Any) : String
  JSON.build(indent: 2) { |builder| canonical_json(node, builder) } + "\n"
end

check_only = ARGV.includes?("--check")

console_path = File.expand_path("../spec/golden/openapi.json", __DIR__)
console_doc = JoobQUI::Api::Server.openapi_document("spec")
console_expected = render_canonical(JSON.parse(console_doc.to_json))

targets = [
  {"spec/golden/openapi.json", console_path, console_expected},
]

if check_only
  stale = false
  targets.each do |(label, path, expected)|
    unless File.exists?(path) && File.read(path) == expected
      STDERR.puts "#{label} is out of date. Run: crystal run scripts/openapi.cr"
      stale = true
    end
  end
  exit 1 if stale
  puts "Canonical OpenAPI 3.1 documents are up to date (#{targets.map(&.[0]).join(", ")})"
else
  targets.each do |(_, path, expected)|
    File.write(path, expected)
    puts "Wrote canonical OpenAPI 3.1 document to #{path}"
  end
end
