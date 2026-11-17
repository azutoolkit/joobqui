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

    it "refuses invalid UTF-8 and non-ASCII characters without raising" do
      JoobQUI::Api::SdkVersion.parse(String.new(Bytes[0x70, 0x79, 0xff, 0x2f, 0x30])).should be_nil
      JoobQUI::Api::SdkVersion.parse(String.new(Bytes[0x70, 0x79, 0x2f, 0x30, 0x2e, 0x37, 0x2e, 0xc0])).should be_nil
      JoobQUI::Api::SdkVersion.parse("python/0.7.0\u00e9").should be_nil
    end

    # The format is at most 46 bytes, so MAX_HEADER (64) only spares the regex a long input: a cost guard.
    it "refuses a header of 65 bytes or more" do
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

    it "accepts X.Y and is false for anything that is not numbered" do
      JoobQUI::Api::SdkVersion.older_minor?("0.6", "0.7").should be_true
      JoobQUI::Api::SdkVersion.older_minor?("0.6.0", "0.7").should be_true
      ["1", "", "a.b.c", "0..1", "1.x", "-1.0.0"].each do |bad|
        JoobQUI::Api::SdkVersion.older_minor?(bad, "0.7.0").should be_false
        JoobQUI::Api::SdkVersion.older_minor?("0.6.0", bad).should be_false
      end
    end
  end

  describe ".below?" do
    it "compares the whole X.Y.Z, as numbers" do
      JoobQUI::Api::SdkVersion.below?("0.7.0", "0.7.1").should be_true
      JoobQUI::Api::SdkVersion.below?("0.6.9", "0.7.0").should be_true
      JoobQUI::Api::SdkVersion.below?("0.9.9", "0.10.0").should be_true
      JoobQUI::Api::SdkVersion.below?("1.99.99", "2.0.0").should be_true
    end

    it "is false for an equal or newer SDK" do
      JoobQUI::Api::SdkVersion.below?("0.7.0", "0.7.0").should be_false
      JoobQUI::Api::SdkVersion.below?("0.7.1", "0.7.0").should be_false
      JoobQUI::Api::SdkVersion.below?("0.10.0", "0.9.9").should be_false
    end

    it "is false when there is no minimum or either side is not X.Y.Z" do
      JoobQUI::Api::SdkVersion.below?("0.6.0", nil).should be_false
      ["", "0.7", "0.7.0.1", "v0.7.0", "0.7.x", "0.7.0-rc1", " 0.7.0", "0.7.0\n", "١.٠.٠"].each do |bad|
        JoobQUI::Api::SdkVersion.below?("0.0.1", bad).should be_false
        JoobQUI::Api::SdkVersion.below?(bad, "9.9.9").should be_false
      end
      JoobQUI::Api::SdkVersion.below?("0.0.1", String.new(Bytes[0x31, 0x2e, 0xff, 0x2e, 0x30])).should be_false
    end

    it "names exactly X.Y.Z a version" do
      JoobQUI::Api::SdkVersion.version?("0.7.0").should be_true
      ["0.7", "v0.7.0", "0.7.0 ", String.new(Bytes[0x31, 0x2e, 0xff, 0x2e, 0x30])].each { |bad| JoobQUI::Api::SdkVersion.version?(bad).should be_false }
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

    it "announces once that it is full" do
      warner = JoobQUI::Api::SdkVersion::Warner.new
      255.times { |i| warner.first_time?("python", "0.#{i}.0") }
      warner.saturated_announcement?.should be_false
      warner.first_time?("python", "0.255.0")
      warner.saturated_announcement?.should be_true
      warner.first_time?("python", "9.9.9").should be_false
      warner.saturated_announcement?.should be_false
    end

    # Under CRYSTAL_WORKERS=1 nothing yields inside the lock, so this checks interleaved callers, not the mutex itself.
    it "counts each pair once when fibers interleave" do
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
