require "spec"
require "../../src/services/settings/live"

describe JoobQUI::Settings::Live do
  after_each { JoobQUI::Settings::Live.reset }

  it "reloads on any other version, a smaller one or a vanished key too, and stops at once" do
    version = Atomic(Int32).new(5)
    reloads = Atomic(Int32).new(0)
    watcher = JoobQUI::Settings::Live.watch(-> { v = version.get; v < 0 ? nil : v.to_s.as(String?) }, -> { reloads.add(1); nil }, every: 5.milliseconds)
    reloads.get.should eq(1) # once at start
    version.set(2)           # Redis flushed and counting again
    50.times { break if reloads.get == 2; sleep 2.milliseconds }
    reloads.get.should eq(2)
    version.set(-1) # the key is gone
    50.times { break if reloads.get == 3; sleep 2.milliseconds }
    reloads.get.should eq(3)
    watcher.stop
    sleep 20.milliseconds
    version.set(9)
    sleep 30.milliseconds
    reloads.get.should eq(3)
  end

  it "waits for a reload under way when it stops" do
    entered = Channel(Nil).new
    finish = Channel(Nil).new
    finished = Atomic(Int32).new(0)
    calls = Atomic(Int32).new(0)
    watcher = JoobQUI::Settings::Live.watch(-> { calls.add(1).to_s.as(String?) }, -> {
      if calls.get > 1
        entered.send(nil)
        finish.receive
        finished.add(1)
      end
      nil
    }, every: 5.milliseconds)
    entered.receive # a reload is under way
    spawn { sleep 20.milliseconds; finish.send(nil) }
    watcher.stop
    finished.get.should eq(1)
  end

  it "reads the environment until it has values, then those, with nil meaning the default" do
    ENV["JOOBQUI_LIVE_SPEC"] = "from-env"
    JoobQUI::Settings::Live.value("JOOBQUI_LIVE_SPEC").should eq("from-env")
    JoobQUI::Settings::Live.replace({"JOOBQUI_LIVE_SPEC" => nil.as(String?)})
    JoobQUI::Settings::Live.value("JOOBQUI_LIVE_SPEC").should be_nil
  ensure
    ENV.delete("JOOBQUI_LIVE_SPEC")
  end
end
