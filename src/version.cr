# The one version of JoobQUI: the `version:` line of shard.yml, read when the program is compiled. Everything that
# names the number (the `version` command, the API description, the SDK generator, the heartbeat) reads this constant;
# `script/version-check` fails when a manifest elsewhere disagrees. Standalone: it requires nothing.
module JoobQUI
  {% begin %}
    {% line = read_file("#{__DIR__}/../shard.yml").lines.find(&.starts_with?("version:")) %}
    {% raise "shard.yml has no `version:` line" if line.nil? %}
    VERSION = {{ line.split(":")[1].split("#")[0].strip }}
  {% end %}
end
