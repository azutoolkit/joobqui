require "./support"
require "file_utils"

private def serve(ui : JoobQUI::Api::StaticUi, method : String, path : String) : {Int32, String, HTTP::Headers}
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  ui.call(HTTP::Server::Context.new(HTTP::Request.new(method, path), response))
  response.close
  parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
  {parsed.status_code, parsed.body, parsed.headers}
end

describe JoobQUI::Api::StaticUi do
  root = File.join(Dir.tempdir, "joobqui-ui-#{Random.rand(1_000_000)}")
  secret = File.join(Dir.tempdir, "joobqui-secret-#{Random.rand(1_000_000)}")

  before_all do
    Dir.mkdir_p(File.join(root, "_nuxt"))
    Dir.mkdir_p(File.join(root, "workflows"))
    File.write(File.join(root, "index.html"), "<html>home</html>")
    File.write(File.join(root, "200.html"), "<html>spa</html>")
    File.write(File.join(root, "workflows", "index.html"), "<html>list</html>")
    File.write(File.join(root, "_nuxt", "app.abc123.js"), "console.log(1)")
    File.write(secret, "top secret")
    File.symlink(secret, File.join(root, "leak.txt"))
  end

  after_all do
    FileUtils.rm_rf(root)
    File.delete?(secret)
  end

  ui = JoobQUI::Api::StaticUi.new(root)

  it "serves the app shell without caching, and fingerprinted assets for a year" do
    status, body, headers = serve(ui, "GET", "/ui/")
    status.should eq(200)
    body.should eq("<html>home</html>")
    headers["Cache-Control"].should eq("no-cache")

    status, _, headers = serve(ui, "GET", "/ui/_nuxt/app.abc123.js")
    status.should eq(200)
    headers["Cache-Control"].should contain("immutable")
    headers["Content-Type"].should contain("javascript")
  end

  it "serves directory pages and falls back to the SPA shell for client-side routes" do
    serve(ui, "GET", "/ui/workflows")[1].should eq("<html>list</html>")
    serve(ui, "GET", "/ui/workflows/some-id")[1].should eq("<html>spa</html>")
    serve(ui, "GET", "/ui/queues")[1].should eq("<html>spa</html>")
  end

  it "gives the app shell to a client-side route whose last segment has a dot (a run id like run.v2)" do
    status, body, _ = serve(ui, "GET", "/ui/workflow-archive/run.v2")
    status.should eq(200)
    body.should eq("<html>spa</html>")
    serve(ui, "GET", "/ui/workflows/order-fulfilment.2026-10")[1].should eq("<html>spa</html>")
  end

  it "still answers 404 for a missing file of a type the build emits" do
    serve(ui, "GET", "/ui/workflows/logo.png")[0].should eq(404)
    serve(ui, "GET", "/ui/workflow-archive/run.json")[0].should eq(404)
    serve(ui, "GET", "/ui/_nuxt/missing.br")[0].should eq(404) # build output: never the shell, whatever the extension
  end

  it "answers 404 for a missing file with an extension (not the SPA shell)" do
    serve(ui, "GET", "/ui/_nuxt/missing.js")[0].should eq(404)
  end

  it "does not escape the root: dot segments, encoded dot segments and symlinks" do
    ["/ui/../etc/passwd", "/ui/%2e%2e/etc/passwd", "/ui/..%2f..%2fetc/passwd", "/ui/leak.txt", "/ui/a%00b"].each do |path|
      status, body, _ = serve(ui, "GET", path)
      body.should_not contain("root:")
      body.should_not contain("top secret")
      (status == 200 && !body.includes?("spa")).should be_false # only the shell may answer
    end
  end

  it "decides caching from the file served, not from the path asked for" do
    status, body, headers = serve(ui, "GET", "/ui/_nuxt/..%2findex.html")

    {status, body}.should eq({200, "<html>home</html>"})
    headers["Cache-Control"].should eq("no-cache")
  end

  it "works when the directory it serves is reached through a symlink" do
    link = "#{root}-link"
    File.symlink(root, link)

    begin
      serve(JoobQUI::Api::StaticUi.new(link), "GET", "/ui/")[1].should eq("<html>home</html>")
    ensure
      File.delete?(link)
    end
  end

  it "supports HEAD, refuses writes, and passes other paths on" do
    status, body, _ = serve(ui, "HEAD", "/ui/")
    {status, body}.should eq({200, ""})
    serve(ui, "POST", "/ui/").first.should eq(405)

    called = false
    ui.next = ->(_c : HTTP::Server::Context) { called = true; nil }
    serve(ui, "GET", "/dashboard")
    called.should be_true
  end
end
