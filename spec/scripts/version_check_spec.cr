require "spec"
require "file_utils"
require "json"

private SCRIPT = File.expand_path("../../script/version-check", __DIR__)

# One line per carrier, as the real file spells it; "%V%" is the version.
private CARRIERS = {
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
  "website/src/data/site.config.ts"                   => "versions: { core: '0.5.6', sdk: '%V%' },",
  "examples/quickstart/elixir/worker.exs"             => %(tag: "v%V%"),
  "docs/site/develop/index.md"                        => %(tag: "v%V%" and {:joobq_ex, "~> %V%"}),
  "docs/site/develop/elixir.md"                       => %(tag: "v%V%" and {:joobq_ex, "~> %V%"} (the SDK is %V%)),
  "docs/site/develop/elixir-and-oban.md"              => "| Young: %V%, not yet on Hex |",
  "website/src/data/sdks.ts"                          => %(tag: "v%V%"),
}

private def fixture(drift = {} of String => String, &)
  root = File.join(Dir.tempdir, "version-check-#{Random::Secure.hex(6)}")
  CARRIERS.each do |path, line|
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.write(File.join(root, path), line.gsub("%V%", drift[path]? || "1.2.3") + "\n")
  end
  yield root
ensure
  FileUtils.rm_rf(root) if root
end

private def check(root : String, args = [] of String) : {Int32, String}
  error = IO::Memory.new
  status = Process.run(SCRIPT, ["--root", root] + args, output: Process::Redirect::Close, error: error)
  {status.exit_code, error.to_s}
end

describe "script/version-check" do
  it "passes when every carrier agrees with shard.yml" do
    fixture { |root| check(root)[0].should eq 0 }
  end

  it "exits 1 naming each drifted file, and only those" do
    fixture({"sdks/go/joobq.go" => "1.2.2", "openapi/joobq-sdk.openapi.json" => "9.9.9", "docs/site/develop/elixir.md" => "0.0.1", "examples/quickstart/elixir/worker.exs" => "0.1.0"}) do |root|
      code, error = check(root)
      code.should eq 1
      %w[sdks/go/joobq.go openapi/joobq-sdk.openapi.json docs/site/develop/elixir.md examples/quickstart/elixir/worker.exs].each { |file| error.should contain file }
      error.should_not contain "sdks/php"
    end
  end

  it "fails when a carrier is missing" do
    fixture do |root|
      File.delete(File.join(root, "sdks/rust/Cargo.toml"))
      check(root)[1].should contain "sdks/rust/Cargo.toml: no version found"
    end
  end

  it "names a carrier that is not valid JSON, and the hand-written website pin" do
    fixture({"website/src/data/sdks.ts" => "0.0.9"}) do |root|
      File.write(File.join(root, "frontend/package.json"), "{ not json")
      error = check(root)[1]
      error.should contain "frontend/package.json: no version found"
      error.should contain "website/src/data/sdks.ts: 0.0.9"
    end
  end

  it "requires --tag to equal v plus the version" do
    fixture do |root|
      check(root, ["--tag", "v1.2.3"])[0].should eq 0
      check(root, ["--tag", "v1.2.4"]).should eq({1, "DRIFT tag v1.2.4: shard.yml says v1.2.3\n"})
    end
  end
end
