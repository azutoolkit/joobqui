require "./tenancy"

module JoobQUI::ControlPlane
  abstract class FleetReader
    abstract def sample(environment : JoobQPro::Tenancy::Environment) : JSON::Any
  end
end
