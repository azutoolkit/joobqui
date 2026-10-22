require "joobq_pro"

module JoobQUI::Workflows
  # The workflow behind "Trigger test workflow": two quick activities around a short timer, so an
  # operator can watch a run go through the engine end to end.
  class SmokeEcho
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      JSON.parse({echoed: input, attempt: ctx.attempt}.to_json)
    end
  end

  JoobQPro::Workflows.register_activity JoobQUI::Workflows::SmokeEcho

  def self.smoke_test : JoobQPro::Workflows::Definition
    JoobQPro::Workflows::Definition.new("smoke-test", [
      JoobQPro::Workflows::Step.activity("hello", "SmokeEcho", input: JSON.parse(%({"from":"${input.source}"}))),
      JoobQPro::Workflows::Step.timer("settle", 1_000_i64, ["hello"]),
      JoobQPro::Workflows::Step.activity("done", "SmokeEcho", ["settle"], input: JSON.parse(%({"after":"${steps.hello.output}"}))),
    ]).validate!
  end
end
