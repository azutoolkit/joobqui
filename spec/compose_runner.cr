# Compiled only into the CI integration target, never the production image.
{% if flag?(:compose_smoke) %}
  require "../src/cli/control_plane_cli"
  uri = URI.parse(JoobQUI::ControlPlane::Configuration.secret(ENV, "DATABASE_URL"))
  # The file is read: the specs set DATABASE_URL, and a name given both ways is refused (CLI.run would exit 1).
  ENV.delete("DATABASE_URL_FILE")
  uri.path = "/joobqui_integration"
  ENV["CONTROL_TEST_DATABASE_URL"] = uri.to_s
  require "./control_plane/*"
{% end %}
