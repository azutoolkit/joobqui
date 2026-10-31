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
    workflow "smoke-test" do
      step "hello", SmokeEcho
      step "settle", Timer, input: output(:hello)
      step "done", SmokeEcho, after: output(:settle)
    end.validate!
  end
end
