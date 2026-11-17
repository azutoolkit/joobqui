require "spec"
require "./version_fixture"

private BUMP    = File.expand_path("../../script/bump", __DIR__)
private CHECK   = File.expand_path("../../script/version-check", __DIR__)
private WRITTEN = %w[shard.yml frontend/package.json examples/quickstart/elixir/worker.exs docs/site/develop/index.md docs/site/develop/elixir.md docs/site/develop/elixir-and-oban.md]

private def run(script : String, root : String, args = [] of String, env : Process::Env = nil) : {Int32, String, String}
  output, error = IO::Memory.new, IO::Memory.new
  status = Process.run(script, ["--root", root] + args, env: env, output: output, error: error)
  {status.exit_code, output.to_s, error.to_s}
end

private def bump(root : String, *args : String) : {Int32, String, String}
  run(BUMP, root, args.to_a)
end

# Runs `bump --generate` with a PATH holding only python3 and, unless nil, a fake `shards` whose body is `shards`.
# The fake binary (nil: none) is a shell script; its sdk:generate and sdk:openapi set the sdks/ and openapi/ versions.
private def generate(root : String, binary : String?, shards : String? = "exit 0") : {Int32, String, String}
  tools = File.join(root, ".tools")
  Dir.mkdir_p(tools)
  File.symlink(Process.find_executable("python3").not_nil!, File.join(tools, "python3"))
  script(File.join(tools, "shards"), shards) if shards
  script(File.join(root, "bin/joobqui-selfhosted"), binary) if binary
  run(BUMP, root, ["1.3.0", "--generate"], {"PATH" => tools})
end

private def script(path : String, body : String) : Nil
  Dir.mkdir_p(File.dirname(path))
  File.write(path, "#!/bin/sh\nPATH=/usr/bin:/bin\nset -e\n#{body}\n")
  File.chmod(path, 0o755)
end

private STABLE = <<-SH
  case "$1" in sdk:generate) find sdks -type f -exec sed -i 's/1\\.2\\.3/1.3.0/g' {} + ;;
    sdk:openapi) sed -i 's/1\\.2\\.3/1.3.0/g' openapi/joobq-sdk.openapi.json ;; esac
  SH

private def snapshot(root : String) : Hash(String, String)
  Dir.glob(File.join(root, "**/*"), match: :dot_files).select { |f| File.file?(f) }.to_h { |f| {f.lchop(root + "/"), File.read(f)} }
end

describe "script/bump" do
  it "rewrites the hand-written carriers and leaves the generated ones alone" do
    VersionFixture.tree do |root|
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
    VersionFixture.tree do |root|
      bump(root, "1.3.0")
      code, _, error = run(CHECK, root)
      code.should eq 1
      error.lines.each { |line| line.should match(/^DRIFT (sdks|openapi)\//) }
      WRITTEN.each { |file| error.should_not contain file }
    end
  end

  it "refuses a version that is not X.Y.Z" do
    VersionFixture.tree do |root|
      before = snapshot(root)
      ["1.3", "v1.3.0", "1.3.0-rc1", "1.x.0", "", "1.3.0.1", "١.٣.٠", "01.3.0", "1.03.0", "1.3.00", "1.3.0\n"].each do |bad|
        bump(root, bad)[0].should eq 2
      end
      snapshot(root).should eq before
    end
  end

  it "refuses the current version unless --force" do
    VersionFixture.tree do |root|
      before = snapshot(root)
      bump(root, "1.2.3")[0].should eq 2
      snapshot(root).should eq before
      bump(root, "1.2.3", "--force")[0].should eq 0
    end
  end

  it "writes nothing with --dry-run, and names what it would change" do
    VersionFixture.tree do |root|
      before = snapshot(root)
      code, out, _ = bump(root, "1.3.0", "--dry-run")
      code.should eq 0
      snapshot(root).should eq before
      WRITTEN.each { |file| out.should contain file }
      out.should_not contain "rewrite sdks/"
    end
  end

  it "writes nothing when a hand-written carrier has no version to replace" do
    VersionFixture.tree do |root|
      File.delete(File.join(root, "docs/site/develop/index.md"))
      before = snapshot(root)
      code, _, error = bump(root, "1.3.0")
      code.should eq 1
      error.should contain "docs/site/develop/index.md"
      snapshot(root).should eq before
    end
  end

  it "--generate builds, regenerates twice and ends with version-check's status" do
    VersionFixture.tree do |root|
      code, out, error = generate(root, STABLE)
      {code, error}.should eq({0, ""})
      out.should contain "shards build joobqui-selfhosted"
      out.scan("sdk:generate\n").size.should eq 2
    end
  end

  it "--generate stops when the second sdk:generate changes sdks/" do
    VersionFixture.tree do |root|
      code, _, error = generate(root, %([ "$1" = sdk:generate ] && date +%N >> sdks/run.log; exit 0))
      code.should eq 1
      error.should contain "sdk:generate is not stable"
    end
  end

  it "--generate stops at a failing step and names it" do
    VersionFixture.tree do |root|
      code, _, error = generate(root, %([ "$1" = sdk:openapi ] && exit 3; exit 0))
      code.should eq 1
      error.should contain "sdk:openapi failed"
    end
  end

  it "--generate refuses to run without shards, even with a binary left from an earlier build" do
    VersionFixture.tree do |root|
      code, _, error = generate(root, STABLE, shards: nil)
      code.should eq 1
      error.should contain "shards"
      WRITTEN.each { |file| File.read(File.join(root, file)).should contain "1.2.3" }
    end
  end

  it "--generate stops when the build leaves no binary" do
    VersionFixture.tree do |root|
      code, _, error = generate(root, nil)
      code.should eq 1
      error.should contain "no bin/joobqui-selfhosted"
    end
  end

  it "keeps CRLF line endings" do
    VersionFixture.tree do |root|
      path = File.join(root, "frontend/package.json")
      File.write(path, %({\r\n  "version": "1.2.3",\r\n  "private": true\r\n}\r\n))
      bump(root, "1.3.0")
      File.read(path).should eq %({\r\n  "version": "1.3.0",\r\n  "private": true\r\n}\r\n)
    end
  end

  it "refuses a carrier that is a symlink and writes nothing" do
    VersionFixture.tree do |root|
      path = File.join(root, "docs/site/develop/elixir-and-oban.md")
      File.rename(path, File.join(root, "elsewhere.md"))
      File.symlink(File.join(root, "elsewhere.md"), path)
      before = snapshot(root)
      code, _, error = bump(root, "1.3.0")
      code.should eq 1
      error.should contain "docs/site/develop/elixir-and-oban.md"
      snapshot(root).should eq before
    end
  end

  it "rewrites every occurrence of a pin, and a second bump to the same version changes nothing" do
    VersionFixture.tree do |root|
      File.write(File.join(root, "docs/site/develop/index.md"), %(tag: "v1.2.3" and {:joobq_ex, "~> 1.2.3"}\nagain tag: "v1.2.3"\n))
      bump(root, "1.3.0")
      File.read(File.join(root, "docs/site/develop/index.md")).should eq %(tag: "v1.3.0" and {:joobq_ex, "~> 1.3.0"}\nagain tag: "v1.3.0"\n)
      before = snapshot(root)
      bump(root, "1.3.0", "--force")
      snapshot(root).should eq before
    end
  end
end
