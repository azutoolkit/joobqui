require "joobq_pro"

module JoobQUI::Workflows
  extend JoobQPro::Workflows::DSL

  # The workflow behind "Trigger test workflow": two quick activities around a short timer, so an
  # operator can watch a run go through the engine end to end.
  class SmokeEcho
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      JSON.parse({echoed: input, attempt: ctx.attempt}.to_json)
    end
  end

  JoobQPro::Workflows.register_activity JoobQUI::Workflows::SmokeEcho

  def self.smoke_test : JoobQPro::Workflows::Blueprint
    workflow "smoke-test" do
      step "hello", SmokeEcho, input: {from: input(:source)}
      timer "settle", for: 1.second
      step "done", SmokeEcho, input: {after: output(:hello)}
    end
  end
end
