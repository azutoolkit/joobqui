require "spec"
require "./version_fixture"

private SCRIPT = File.expand_path("../../script/version-check", __DIR__)

private def check(root : String, args = [] of String) : {Int32, String}
  error = IO::Memory.new
  status = Process.run(SCRIPT, ["--root", root] + args, output: Process::Redirect::Close, error: error)
  {status.exit_code, error.to_s}
end

describe "script/version-check" do
  it "passes when every carrier agrees with shard.yml" do
    VersionFixture.tree { |root| check(root)[0].should eq 0 }
  end

  it "exits 1 naming each drifted file, and only those" do
    VersionFixture.tree({"sdks/go/joobq.go" => "1.2.2", "openapi/joobq-sdk.openapi.json" => "9.9.9", "docs/site/develop/elixir.md" => "0.0.1", "examples/quickstart/elixir/worker.exs" => "0.1.0"}) do |root|
      code, error = check(root)
      code.should eq 1
      %w[sdks/go/joobq.go openapi/joobq-sdk.openapi.json docs/site/develop/elixir.md examples/quickstart/elixir/worker.exs].each { |file| error.should contain file }
      error.should_not contain "sdks/php"
    end
  end

  it "fails when a carrier is missing" do
    VersionFixture.tree do |root|
      File.delete(File.join(root, "sdks/rust/Cargo.toml"))
      check(root)[1].should contain "sdks/rust/Cargo.toml: no version found"
    end
  end

  it "names a carrier that is not valid JSON, and a drifted prose copy" do
    VersionFixture.tree({"docs/site/develop/elixir-and-oban.md" => "0.0.9"}) do |root|
      File.write(File.join(root, "frontend/package.json"), "{ not json")
      error = check(root)[1]
      error.should contain "frontend/package.json: no version found"
      error.should contain "docs/site/develop/elixir-and-oban.md: 0.0.9"
    end
  end

  it "requires --tag to equal v plus the version" do
    VersionFixture.tree do |root|
      check(root, ["--tag", "v1.2.3"])[0].should eq 0
      check(root, ["--tag", "v1.2.4"]).should eq({1, "DRIFT tag v1.2.4: shard.yml says v1.2.3\n"})
    end
  end
end
