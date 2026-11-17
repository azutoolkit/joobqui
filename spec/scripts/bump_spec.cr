require "spec"
require "./version_fixture"

private BUMP    = File.expand_path("../../script/bump", __DIR__)
private CHECK   = File.expand_path("../../script/version-check", __DIR__)
private WRITTEN = %w[shard.yml frontend/package.json examples/quickstart/elixir/worker.exs docs/site/develop/index.md docs/site/develop/elixir.md docs/site/develop/elixir-and-oban.md]

private def run(script : String, root : String, args = [] of String) : {Int32, String, String}
  output, error = IO::Memory.new, IO::Memory.new
  status = Process.run(script, ["--root", root] + args, output: output, error: error)
  {status.exit_code, output.to_s, error.to_s}
end

private def bump(root : String, *args : String) : {Int32, String, String}
  run(BUMP, root, args.to_a)
end

private def snapshot(root : String) : Hash(String, String)
  Dir.glob(File.join(root, "**/*"), match: :dot_files).select { |f| File.file?(f) }.to_h { |f| {f.lchop(root + "/"), File.read(f)} }
end

describe "script/bump" do
  it "rewrites the hand-written carriers and leaves the generated ones alone" do
    version_fixture do |root|
      File.write(File.join(root, "frontend/package.json"), %({\n  "name": "console",\n  "version": "1.2.3",\n  "private": true\n}\n))
      before = snapshot(root)
      code, out, _ = bump(root, "1.3.0")
      after = snapshot(root)
      code.should eq 1 # the generated carriers still say 1.2.3
      out.should contain "sdk:generate"
      WRITTEN.each { |file| after[file].should contain "1.3.0" }
      after["frontend/package.json"].should eq %({\n  "name": "console",\n  "version": "1.3.0",\n  "private": true\n}\n)
      after["docs/site/develop/elixir.md"].should eq %(tag: "v1.3.0" and {:joobq_ex, "~> 1.3.0"} (the SDK is 1.3.0)\n)
      (after.keys - WRITTEN).each { |file| after[file].should eq before[file] }
    end
  end

  it "leaves only drift in the generated carriers" do
    version_fixture do |root|
      bump(root, "1.3.0")
      code, _, error = run(CHECK, root)
      code.should eq 1
      error.lines.each { |line| line.should match(/^DRIFT (sdks|openapi)\//) }
      WRITTEN.each { |file| error.should_not contain file }
    end
  end

  it "refuses a version that is not X.Y.Z" do
    version_fixture do |root|
      before = snapshot(root)
      ["1.3", "v1.3.0", "1.3.0-rc1", "1.x.0", "", "1.3.0.1", "١.٣.٠"].each do |bad|
        bump(root, bad)[0].should eq 2
      end
      snapshot(root).should eq before
    end
  end

  it "refuses the current version unless --force" do
    version_fixture do |root|
      before = snapshot(root)
      bump(root, "1.2.3")[0].should eq 2
      snapshot(root).should eq before
      bump(root, "1.2.3", "--force")[0].should eq 0
    end
  end

  it "writes nothing with --dry-run, and names what it would change" do
    version_fixture do |root|
      before = snapshot(root)
      code, out, _ = bump(root, "1.3.0", "--dry-run")
      code.should eq 0
      snapshot(root).should eq before
      WRITTEN.each { |file| out.should contain file }
      out.should_not contain "rewrite sdks/"
    end
  end

  it "writes nothing when a hand-written carrier has no version to replace" do
    version_fixture do |root|
      File.delete(File.join(root, "docs/site/develop/index.md"))
      before = snapshot(root)
      code, _, error = bump(root, "1.3.0")
      code.should eq 1
      error.should contain "docs/site/develop/index.md"
      snapshot(root).should eq before
    end
  end
end
