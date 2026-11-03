require "spec"
require "../config/initializers/secret_files"

private def with_secret_file(content : String, &)
  file = File.tempfile("joobqui-secret") { |io| io << content }
  begin
    yield file.path
  ensure
    file.delete
  end
end

describe JoobQUI::SecretFiles do
  it "puts the trimmed text of NAME_FILE in NAME and drops NAME_FILE" do
    with_secret_file("  s3cret\n") do |path|
      env = {"DATABASE_URL_FILE" => path}

      JoobQUI::SecretFiles.load(%w[DATABASE_URL], env).should be_nil
      env["DATABASE_URL"].should eq("s3cret")
      env.has_key?("DATABASE_URL_FILE").should be_false
    end
  end

  it "leaves a name that has no _FILE alone, and does nothing for names that are not set" do
    env = {"SESSION_SECRET" => "direct"}

    JoobQUI::SecretFiles.load(%w[SESSION_SECRET REDIS_URL], env).should be_nil
    env.should eq({"SESSION_SECRET" => "direct"})
  end

  it "refuses a name set both ways, and changes nothing for it" do
    with_secret_file("from-file") do |path|
      env = {"SESSION_SECRET" => "direct", "SESSION_SECRET_FILE" => path}

      JoobQUI::SecretFiles.load(%w[SESSION_SECRET], env).should eq("Set either SESSION_SECRET or SESSION_SECRET_FILE.")
      env["SESSION_SECRET"].should eq("direct")
      env.has_key?("SESSION_SECRET_FILE").should be_true
    end
  end

  it "refuses a file that cannot be read" do
    env = {"REDIS_URL_FILE" => "/nonexistent/joobqui/secret"}

    JoobQUI::SecretFiles.load(%w[REDIS_URL], env).should eq("Cannot read REDIS_URL_FILE.")
    env.has_key?("REDIS_URL").should be_false
  end

  it "stops at the first problem" do
    with_secret_file("ok") do |path|
      env = {"A_FILE" => "/nonexistent/x", "B_FILE" => path}

      JoobQUI::SecretFiles.load(%w[A B], env).should eq("Cannot read A_FILE.")
      env.has_key?("B").should be_false
    end
  end

  it "loads several names in one call" do
    with_secret_file("one") do |first|
      with_secret_file("two") do |second|
        env = {"A_FILE" => first, "B_FILE" => second}

        JoobQUI::SecretFiles.load(%w[A B], env).should be_nil
        {env["A"], env["B"]}.should eq({"one", "two"})
      end
    end
  end
end
