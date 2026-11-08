require "./spec_helper"

private class MetricsProbeJob
  include JoobQ::Job

  def initialize
    @queue = "metrics_probe_#{Random::Secure.hex(4)}"
  end

  def perform; end
end

# The metrics middleware is in every process's job pipeline from the start and works only while Pro is licensed, so a
# worker that receives its Pro key after it started records metrics from then on, without a restart.
describe JoobQUI::Pro::LicensedMetrics do
  after_all { JoobQPro::Middleware::Metrics.stop_if_started }

  it "is in the pipeline JoobQ builds at start" do
    JoobQ.config.middlewares.any?(JoobQUI::Pro::LicensedMetrics).should be_true
  end

  it "passes jobs straight through without a licence, then records them once a key arrives" do
    job = MetricsProbeJob.new
    queue = JoobQ::Queue(MetricsProbeJob).new(job.queue, 1)
    middleware = JoobQUI::Pro::LicensedMetrics.new
    ran = 0
    ProLicense.without do
      middleware.call(job, queue, "w1", -> { ran += 1; nil })
      ran.should eq(1)
      JoobQPro::Middleware::Metrics.instance?.try(&.metrics_by_queue.has_key?(job.queue)).should_not be_true
    end
    # The licence is back (the worker's key arrived): the same middleware now records the queue's metrics.
    middleware.call(job, queue, "w1", -> { ran += 1; nil })
    ran.should eq(2)
    JoobQPro::Middleware::Metrics.instance.metrics_by_queue.has_key?(job.queue).should be_true
  end
end
