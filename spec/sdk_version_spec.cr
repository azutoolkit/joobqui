require "spec"
require "../src/services/api/sdk_version"

describe JoobQUI::Api::SdkVersion do
  describe ".parse" do
    it "reads a language and a version" do
      JoobQUI::Api::SdkVersion.parse("python/0.7.0").should eq({"python", "0.7.0"})
      JoobQUI::Api::SdkVersion.parse("typescript/12.34.56").should eq({"typescript", "12.34.56"})
    end

    it "treats an absent, empty or garbled header as nothing" do
      [nil, "", "python", "python/", "/0.7.0", "python/0.7", "python/v0.7.0", "py thon/0.7.0", "x/0.7.0",
       "averyveryverylonglanguage/0.7.0", "python/0.7.0-rc1", "python 0.7.0"].each do |header|
        JoobQUI::Api::SdkVersion.parse(header).should be_nil
      end
    end

    it "refuses upper case, extra segments, non-ASCII digits and trailing newlines" do
      ["Python/0.7.0", "python/0.7.0/extra", "python/0.7.0.1", "python/٠.٧.٠", "python/0.7.0\n", "pythön/0.7.0"].each do |header|
        JoobQUI::Api::SdkVersion.parse(header).should be_nil
      end
    end

    it "refuses long input" do
      JoobQUI::Api::SdkVersion.parse("python/#{"1" * 5000}.0.0").should be_nil
      JoobQUI::Api::SdkVersion.parse("a" * 10_000).should be_nil
    end
  end

  describe ".older_minor?" do
    it "is true for an older minor or major" do
      JoobQUI::Api::SdkVersion.older_minor?("0.6.9", "0.7.0").should be_true
      JoobQUI::Api::SdkVersion.older_minor?("0.99.0", "1.0.0").should be_true
    end

    it "ignores the patch" do
      JoobQUI::Api::SdkVersion.older_minor?("0.7.0", "0.7.5").should be_false
      JoobQUI::Api::SdkVersion.older_minor?("0.7.9", "0.7.0").should be_false
    end

    it "is false for an equal or newer SDK" do
      JoobQUI::Api::SdkVersion.older_minor?("0.7.0", "0.7.0").should be_false
      JoobQUI::Api::SdkVersion.older_minor?("0.8.0", "0.7.0").should be_false
      JoobQUI::Api::SdkVersion.older_minor?("2.0.0", "1.9.0").should be_false
    end

    it "compares numbers, not text" do
      JoobQUI::Api::SdkVersion.older_minor?("0.9.0", "0.10.0").should be_true
    end
  end

  describe JoobQUI::Api::SdkVersion::Warner do
    it "says first time once per pair" do
      warner = JoobQUI::Api::SdkVersion::Warner.new
      warner.first_time?("python", "0.6.0").should be_true
      warner.first_time?("python", "0.6.0").should be_false
      warner.first_time?("python", "0.6.1").should be_true
      warner.first_time?("go", "0.6.0").should be_true
      warner.size.should eq 3
    end

    it "stops adding and warning once full" do
      warner = JoobQUI::Api::SdkVersion::Warner.new
      256.times { |i| warner.first_time?("python", "0.#{i}.0").should be_true }
      warner.first_time?("python", "9.9.9").should be_false
      warner.first_time?("go", "0.0.0").should be_false
      warner.size.should eq 256
    end

    it "counts each pair once across fibers" do
      warner = JoobQUI::Api::SdkVersion::Warner.new
      firsts = Channel(Bool).new(400)
      done = Channel(Nil).new
      8.times do
        spawn do
          50.times do |i|
            firsts.send(warner.first_time?("ruby", "0.#{i}.0"))
            Fiber.yield
          end
          done.send(nil)
        end
      end
      8.times { done.receive }
      results = Array.new(400) { firsts.receive }
      results.count(true).should eq 50
      warner.size.should eq 50
    end
  end
end
