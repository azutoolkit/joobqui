require "spec"
require "joobq"
require "joobq/pro"
require "../src/utils/samples"

describe JoobQUI::Samples do
  it "is on unless JOOBQUI_SAMPLES says off" do
    JoobQUI::Samples.enabled?(nil).should be_true
    JoobQUI::Samples.enabled?("on").should be_true
    JoobQUI::Samples.enabled?("").should be_true
    JoobQUI::Samples.enabled?("off").should be_false
    JoobQUI::Samples.enabled?(" OFF ").should be_false
  end

  it "takes only the sample queues out of the configuration" do
    config = JoobQ::Configure.new
    (JoobQUI::Samples::QUEUES + ["orders"]).each do |name|
      config.queue_configs[name] = {job_class_name: "AnyJob", workers: 1, throttle: nil}
    end

    JoobQUI::Samples.drop_queues(config)

    config.queue_configs.keys.should eq ["orders"]
  end
end
