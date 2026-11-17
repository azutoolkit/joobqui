require "file_utils"

module VersionFixture
  # One line per carrier, as the real file spells it; "%V%" is the version.
  CARRIERS = {
    "shard.yml"                                         => "version: %V%",
    "sdks/python/pyproject.toml"                        => %(version = "%V%"),
    "sdks/python/joobq/__init__.py"                     => %(SDK_VERSION = "%V%"),
    "sdks/typescript/package.json"                      => %({"version": "%V%"}),
    "sdks/typescript/src/index.ts"                      => "export const SDK_VERSION = '%V%'",
    "sdks/ruby/joobq.gemspec"                           => %(  spec.version = "%V%"),
    "sdks/ruby/lib/joobq.rb"                            => %(  SDK_VERSION = "%V%"),
    "sdks/rust/Cargo.toml"                              => %(version = "%V%"),
    "sdks/rust/src/lib.rs"                              => %(pub const SDK_VERSION: &str = "%V%";),
    "sdks/java/pom.xml"                                 => "<artifactId>joobq</artifactId>\n<version>%V%</version>",
    "sdks/java/src/main/java/io/joobq/JoobQClient.java" => %(public static final String SDK_VERSION = "%V%";),
    "sdks/dotnet/JoobQ.csproj"                          => "<Version>%V%</Version>",
    "sdks/dotnet/JoobQClient.cs"                        => %(public const string Version = "%V%";),
    "sdks/elixir/mix.exs"                               => %(  @version "%V%"),
    "sdks/elixir/lib/joobq.ex"                          => %(  @sdk_version "%V%"),
    "sdks/go/joobq.go"                                  => %(const SDKVersion = "%V%"),
    "sdks/php/src/JoobQClient.php"                      => "const SDK_VERSION = '%V%';",
    "openapi/joobq-sdk.openapi.json"                    => %({"info": {"version": "%V%"}}),
    "frontend/package.json"                             => %({"version": "%V%"}),
    "examples/quickstart/elixir/worker.exs"             => %(tag: "v%V%"),
    "docs/site/develop/index.md"                        => %(tag: "v%V%" and {:joobq_ex, "~> %V%"}),
    "docs/site/develop/elixir.md"                       => %(tag: "v%V%" and {:joobq_ex, "~> %V%"} (the SDK is %V%)),
    "docs/site/develop/elixir-and-oban.md"              => "| Young: %V%, not yet on Hex |",
  }

  # A tree with every carrier at 1.2.3 (or what `drift` says), yielded as its root.
  def self.tree(drift = {} of String => String, &)
    root = File.join(Dir.tempdir, "version-check-#{Random::Secure.hex(6)}")
    CARRIERS.each do |path, line|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), line.gsub("%V%", drift[path]? || "1.2.3") + "\n")
    end
    yield root
  ensure
    FileUtils.rm_rf(root) if root
  end
end
