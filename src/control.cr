# SaaS entrypoint deliberately excludes legacy config initializers and workers.
require "./cli/control_plane_cli"
exit JoobQUI::ControlPlane::CLI.run(ARGV)
