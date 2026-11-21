require "spec"
require "joobq"
require "../../src/services/schedules"

private def with_env(value : String?, &)
  old = ENV["JOOBQ_FIRE_YAML_SCHEDULERS"]?
  value ? (ENV["JOOBQ_FIRE_YAML_SCHEDULERS"] = value) : ENV.delete("JOOBQ_FIRE_YAML_SCHEDULERS")
  yield
ensure
  old ? (ENV["JOOBQ_FIRE_YAML_SCHEDULERS"] = old) : ENV.delete("JOOBQ_FIRE_YAML_SCHEDULERS")
end

describe JoobQUI::Schedules::Runner do
  describe ".take_over_yaml_schedules!" do
    it "turns JoobQ's own firing of the YAML schedules off, so this runner is the only firer" do
      setting = JoobQ.config.fire_yaml_schedulers_setting
      with_env(nil) do
        JoobQ.config.fire_yaml_schedulers = true
        JoobQ.config.fire_yaml_schedulers?.should be_true

        JoobQUI::Schedules::Runner.take_over_yaml_schedules!
        JoobQ.config.fire_yaml_schedulers?.should be_false
      end
    ensure
      JoobQ.config.fire_yaml_schedulers = setting.nil? ? true : setting
    end

    it "refuses to start when JOOBQ_FIRE_YAML_SCHEDULERS=true, which JoobQ reads before the setting and would double every schedule" do
      setting = JoobQ.config.fire_yaml_schedulers_setting
      with_env("true") do
        expect_raises(JoobQUI::Schedules::Runner::ConfigurationError, /JOOBQ_FIRE_YAML_SCHEDULERS/) do
          JoobQUI::Schedules::Runner.take_over_yaml_schedules!
        end
      end
    ensure
      JoobQ.config.fire_yaml_schedulers = setting.nil? ? true : setting
    end
  end
end
