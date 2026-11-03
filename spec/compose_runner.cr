# Compiled only into the CI integration target, never the production image.
{% if flag?(:compose_smoke) %}
  require "../config/initializers/control_plane"
  uri = URI.parse(JoobQUI::ControlPlane::Configuration.secret(ENV, "DATABASE_URL"))
  uri.path = "/joobqui_integration"
  ENV["CONTROL_TEST_DATABASE_URL"] = uri.to_s
  require "./control_plane/*"
{% end %}
