require "./spec_helper"

private class MetricsProbeJob
  include JoobQ::Job

  def initialize
    @queue = "metrics_probe_#{Random::Secure.hex(4)}"
  end

  def perform; end
end

# The JoobQ Pro metrics middleware is in every process's job pipeline from the start, with no key of any kind.
describe "JoobQUI::Pro.start_metrics" do
  after_all { JoobQPro::Middleware::Metrics.stop_if_started }

  it "is in the pipeline JoobQ builds at start" do
    JoobQ.config.middlewares.any?(JoobQPro::Middleware::Metrics).should be_true
  end

  it "records a queue's jobs with no licence key in the environment" do
    ENV.has_key?("JOOBQ_PRO_LICENSE").should be_false
    job = MetricsProbeJob.new
    queue = JoobQ::Queue(MetricsProbeJob).new(job.queue, 1)
    ran = 0
    JoobQUI::Pro.start_metrics.call(job, queue, "w1", -> { ran += 1; nil })
    ran.should eq(1)
    JoobQPro::Middleware::Metrics.instance.metrics_by_queue.has_key?(job.queue).should be_true
  end
end
