# Writes, or with --check compares, the console's canonical OpenAPI 3.1 document (spec/golden/openapi.json). JoobQ Pro
# is always part of the server, so the document lists the workflow and alert routes in every process.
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

label = "spec/golden/openapi.json"
path = File.expand_path("../#{label}", __DIR__)
expected = render_canonical(JSON.parse(JoobQUI::Api::Server.openapi_document("spec").to_json))

if check_only
  unless File.exists?(path) && File.read(path) == expected
    STDERR.puts "#{label} is out of date. Run: crystal run scripts/openapi.cr"
    exit 1
  end
  puts "Canonical OpenAPI 3.1 document is up to date (#{label})"
else
  File.write(path, expected)
  puts "Wrote canonical OpenAPI 3.1 document to #{path}"
end
