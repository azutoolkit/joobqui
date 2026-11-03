require "spec"
require "../../src/services/api"

describe JoobQUI::Api::LoginThrottle do
  it "refuses after the limit, says how long to wait, and forgets as failures age out" do
    now = Time.instant
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 3, window: 1.minute, clock: -> { now })

    3.times { throttle.failed("a") }
    throttle.retry_after("a").should eq(60)

    now += 20.seconds
    throttle.retry_after("a").should eq(40)

    now += 41.seconds
    throttle.retry_after("a").should be_nil
  end

  it "keeps clients and users apart, and a success clears the count" do
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 2)

    2.times { throttle.failed("1.2.3.4|ada") }
    throttle.retry_after("1.2.3.4|ada").should_not be_nil
    throttle.retry_after("1.2.3.4|grace").should be_nil
    throttle.retry_after("5.6.7.8|ada").should be_nil

    throttle.succeeded("1.2.3.4|ada")
    throttle.retry_after("1.2.3.4|ada").should be_nil
  end

  it "records an attempt while it checks, so only `limit` of a parallel burst get through" do
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 3, window: 1.minute)
    answers = Channel(Int32?).new

    20.times { spawn { answers.send(throttle.attempt("busy")) } }
    allowed = 0
    20.times { allowed += 1 if answers.receive.nil? }

    allowed.should eq(3)
    throttle.attempt("busy").not_nil!.should be > 0 # seconds to wait
    throttle.attempt("someone else").should be_nil
  end

  it "does not record the attempt it refuses" do
    now = Time.instant
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 1, window: 1.minute, clock: -> { now })
    throttle.attempt("a").should be_nil

    now += 30.seconds
    throttle.attempt("a").should eq(30)
    throttle.attempt("a").should eq(30) # the refused tries did not push the wait out

    now += 31.seconds
    throttle.attempt("a").should be_nil
  end

  it "does not grow without bound" do
    throttle = JoobQUI::Api::LoginThrottle.new(limit: 1)

    (JoobQUI::Api::LoginThrottle::MAX_KEYS + 50).times { |i| throttle.failed("k#{i}") }

    throttle.retry_after("k#{JoobQUI::Api::LoginThrottle::MAX_KEYS + 49}").should_not be_nil
    throttle.retry_after("k0").should be_nil # the oldest was dropped
  end
end
