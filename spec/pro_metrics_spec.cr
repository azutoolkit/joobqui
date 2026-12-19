require "./spec_helper"

private class MetricsProbeJob
  include JoobQ::Job

  def initialize
    @queue = "metrics_probe_#{Random::Secure.hex(4)}"
  end

  def perform; end
end

# The metrics middleware is in every process's job pipeline from the start. It builds JoobQ Pro's collector (a singleton
# that starts a flush fiber) at the first job, not when the pipeline is configured.
describe JoobQUI::Pro::Metrics do
  after_all { JoobQPro::Middleware::Metrics.stop_if_started }

  it "is in the pipeline JoobQ builds at start" do
    JoobQ.config.middlewares.any?(JoobQUI::Pro::Metrics).should be_true
  end

  it "runs the job and records its queue's metrics, with no JoobQ Pro key in the process" do
    JoobQUI::Licensing::ProKeyBinding.current.should be_nil
    job = MetricsProbeJob.new
    queue = JoobQ::Queue(MetricsProbeJob).new(job.queue, 1)
    middleware = JoobQUI::Pro::Metrics.new
    middleware.matches?(job, queue).should be_true
    ran = 0
    middleware.call(job, queue, "w1", -> { ran += 1; nil })
    ran.should eq(1)
    JoobQPro::Middleware::Metrics.instance.metrics_by_queue.has_key?(job.queue).should be_true
  end
end
